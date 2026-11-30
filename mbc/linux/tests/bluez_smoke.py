"""Run against a private D-Bus daemon and an isolated X11 desktop; no hardware I/O.

Requires Python 3 with dbus-next, dbus-daemon, and Xvfb. Pass the Linux mbc binary, display, width, and height.
"""
import asyncio
import os
import subprocess
import sys

from dbus_next import Message, MessageType, Variant
from dbus_next.aio import MessageBus

ADAPTER = '/org/bluez/hci0'
DEVICE = ADAPTER + '/dev_02_00_00_00_00_01'
SERVICE = DEVICE + '/service0001'
RX, TX = SERVICE + '/char0002', SERVICE + '/char0003'
NS = 'org.bluez.'
GATT = NS + 'GattCharacteristic1'
PROPS = 'org.freedesktop.DBus.Properties'


def uuid(n):
    return Variant('s', f'6e40000{n}-b5a3-f393-e0a9-e50e24dcca9e')


def objects():
    return {
        ADAPTER: {NS + 'Adapter1': {'Powered': Variant('b', True)}},
        DEVICE: {NS + 'Device1': {'Name': Variant('s', 'pilot-2'), 'Paired': Variant('b', True),
                                'Connected': Variant('b', True), 'ServicesResolved': Variant('b', True)}},
        SERVICE: {NS + 'GattService1': {'UUID': uuid(1)}},
        RX: {GATT: {'UUID': uuid(2), 'Flags': Variant('as', ['write'])}},
        TX: {GATT: {'UUID': uuid(3), 'Flags': Variant('as', ['notify'])}},
    }


async def main(binary, address, display, width, height):
    sync = f'screen {width} {height}'
    bus = await MessageBus(bus_address=address).connect()
    await bus.request_name('org.bluez')
    managed = objects()
    writes = []
    subscribed = False
    screen_supported = True

    def handler(msg):
        nonlocal subscribed
        if msg.message_type != MessageType.METHOD_CALL:
            return
        if msg.member == 'GetManagedObjects':
            return Message.new_method_return(msg, 'a{oa{sa{sv}}}', [managed])
        if msg.interface == PROPS and msg.member == 'Get':
            value = managed.get(msg.path, {}).get(msg.body[0], {}).get(msg.body[1])
            if value is None:
                return Message.new_error(msg, 'org.freedesktop.DBus.Error.UnknownProperty', 'fixture property absent')
            return Message.new_method_return(msg, 'v', [value])
        if msg.interface == PROPS and msg.member == 'GetAll':
            return Message.new_method_return(msg, 'a{sv}', [managed.get(msg.path, {}).get(msg.body[0], {})])
        if msg.path == TX and msg.member in ('StartNotify', 'StopNotify'):
            subscribed = msg.member == 'StartNotify'
            return Message.new_method_return(msg)
        if msg.path == RX and msg.member == 'WriteValue':
            if not subscribed or msg.body[1]['type'].value != 'request':
                return Message.new_error(msg, 'org.bluez.Error.Failed', 'require subscription and write response')
            raw = bytes(msg.body[0]); assert raw.endswith(b'\n')
            command = raw[:-1].decode('ascii'); writes.append(command)
            if command.startswith('screen ') and not screen_supported:
                reply = 'ERR unknown: screen'
            elif command == 'status':
                reply = 'OK connected=yes'
            elif command.startswith('type '):
                reply = f'OK type "{command[5:]}"'
            else:
                reply = 'OK ' + command
            notification = Message.new_signal(TX, PROPS, 'PropertiesChanged', 'sa{sv}as',
                                              [GATT, {'Value': Variant('ay', reply.encode())}, []])
            asyncio.get_running_loop().call_soon(bus.send, notification)
            return Message.new_method_return(msg)

    bus.add_message_handler(handler)

    async def call(*args, **overrides):
        env = {**os.environ, 'DBUS_SYSTEM_BUS_ADDRESS': address, 'DISPLAY': display, 'XDG_SESSION_TYPE': 'x11', **overrides}
        env.pop('WAYLAND_DISPLAY', None)
        proc = await asyncio.create_subprocess_exec(binary, *args, env=env,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
        out, err = await asyncio.wait_for(proc.communicate(), 12)
        return proc.returncode, out.decode(), err.decode()

    rc, out, err = await call('--status', '--move', '52,54', '--click', '--type', 'test')
    assert rc == 0, err
    assert writes == ['status', sync, 'move 52 54', sync, 'click 52 54', 'type test'], writes
    assert 'test' not in out
    writes.clear()
    screen_supported = False
    rc, _, err = await call('--click', '20,30', '--status')
    assert rc != 0 and 'no pointer input sent' in err and writes == [sync], (rc, err, writes)
    writes.clear()
    rc, _, err = await call('--move', '20,30', XDG_SESSION_TYPE='wayland')
    assert rc != 0 and 'X11 session' in err and not writes, (rc, err, writes)
    print('Ubuntu smoke: X11 geometry, BlueZ subscription/write/ACK ordering, legacy firmware and Wayland rejection passed')
    bus.disconnect()


if __name__ == '__main__':
    # Xvfb and this private bus are owned only by the test; never use host D-Bus.
    with subprocess.Popen(['dbus-daemon', '--session', '--nofork', '--print-address=1'],
                          stdout=subprocess.PIPE, text=True) as daemon:
        try:
            asyncio.run(main(sys.argv[1], daemon.stdout.readline().strip(), *sys.argv[2:5]))
        finally:
            daemon.terminate()
