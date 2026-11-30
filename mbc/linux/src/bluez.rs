use crate::{plan::Plan, protocol::Packet, Result};
use bluer::{
    gatt::{
        remote::{Characteristic, CharacteristicWriteRequest},
        WriteOp,
    },
    Adapter, Address, Device, Session, Uuid,
};
use futures_util::{Stream, StreamExt};
use std::{
    os::{
        linux::net::SocketAddrExt as _,
        unix::net::{SocketAddr, UnixListener},
    },
    pin::Pin,
    time::Duration,
};

pub const TIMEOUT: Duration = Duration::from_secs(20);
const NUS: Uuid = Uuid::from_u128(0x6e400001_b5a3_f393_e0a9_e50e24dcca9e);
const RX: Uuid = Uuid::from_u128(0x6e400002_b5a3_f393_e0a9_e50e24dcca9e);
const TX: Uuid = Uuid::from_u128(0x6e400003_b5a3_f393_e0a9_e50e24dcca9e);

pub async fn adapter(session: &Session, plan: &Plan) -> Result<Adapter> {
    let adapter = match plan.adapter.as_deref() {
        Some(name) => session.adapter(name)?,
        None => {
            let mut powered = Vec::new();
            for name in session.adapter_names().await? {
                let adapter = session.adapter(&name)?;
                if adapter.is_powered().await? {
                    powered.push(adapter);
                }
            }
            if powered.len() != 1 {
                return Err("expected one powered Bluetooth adapter; check Ubuntu Bluetooth settings or select --adapter hciN".into());
            }
            powered.pop().unwrap()
        }
    };
    if !adapter.is_powered().await? {
        return Err("selected Bluetooth adapter is powered off".into());
    }
    Ok(adapter)
}

async fn paired(adapter: &Adapter) -> Result<Vec<(Address, Option<String>, Device)>> {
    let mut items = Vec::new();
    for address in adapter.device_addresses().await? {
        let device = adapter.device(address)?;
        if device.is_paired().await? {
            items.push((address, device.name().await?, device));
        }
    }
    Ok(items)
}

pub async fn list(adapter: &Adapter) -> Result<serde_json::Value> {
    let mut result = Vec::new();
    for (address, name, device) in paired(adapter).await? {
        result.push(serde_json::json!({"address":address.to_string(), "name":name, "connected":device.is_connected().await?}));
    }
    Ok(serde_json::json!({"adapter":adapter.name(), "devices":result}))
}

pub struct Wire {
    notifications: Pin<Box<dyn Stream<Item = Vec<u8>>>>,
    rx: Characteristic,
    _lock: UnixListener,
}
impl Wire {
    pub async fn open(adapter: &Adapter, selected: Option<Address>) -> Result<Self> {
        let mut candidates = paired(adapter)
            .await?
            .into_iter()
            .filter(|(address, name, _)| {
                selected.map_or_else(|| name.as_deref() == Some("pilot-2"), |v| v == *address)
            });
        let (address, _, device) = candidates.next().ok_or("paired pilot-2 not found; pair it in Ubuntu settings or select a paired --device address")?;
        if candidates.next().is_some() {
            return Err("multiple paired pilot-2 devices; choose one with --device".into());
        }
        // An abstract Unix socket serializes local MBC clients without touching the HID link.
        let lock_name = format!("mbc.pilot-2.{}.{address}", adapter.name());
        let lock = UnixListener::bind_addr(&SocketAddr::from_abstract_name(lock_name.as_bytes())?)
            .map_err(|e| format!("cannot acquire exclusive MBC session for {address}: {e}"))?;
        if !device.is_connected().await? {
            device.connect().await?;
        }
        let mut rx = None;
        let mut tx = None;
        for service in device.services().await? {
            if service.uuid().await? != NUS {
                continue;
            }
            for ch in service.characteristics().await? {
                let slot = match ch.uuid().await? {
                    RX => &mut rx,
                    TX => &mut tx,
                    _ => continue,
                };
                if slot.replace(ch).is_some() {
                    return Err("duplicate pilot-2 command characteristic".into());
                }
            }
        }
        let rx = rx.ok_or("pilot-2 write characteristic not found; check firmware")?;
        let tx = tx.ok_or("pilot-2 notify characteristic not found; check firmware")?;
        if !rx.flags().await?.write || !tx.flags().await?.notify {
            return Err("firmware must support write with response and TX notifications".into());
        }
        let notifications = Box::pin(tx.notify().await?);
        Ok(Self {
            _lock: lock,
            rx,
            notifications,
        })
    }
}
impl Packet for Wire {
    async fn exchange(&mut self, command: &str) -> Result<Vec<u8>> {
        tokio::time::timeout(TIMEOUT, async {
            self.rx
                .write_ext(
                    format!("{command}\n").as_bytes(),
                    &CharacteristicWriteRequest {
                        op_type: WriteOp::Request,
                        ..Default::default()
                    },
                )
                .await
                .map_err(|_| "BlueZ could not confirm the GATT write")?;
            self.notifications
                .next()
                .await
                .ok_or_else(|| "BLE notifications closed".into())
        })
        .await
        .map_err(|_| "timed out waiting for BLE write and firmware response")?
    }
}
