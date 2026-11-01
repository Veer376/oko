#!/usr/bin/env python3
"""Chrome-owned rendezvous for the paired Companion browser extension.

Only bounded native-messaging frames reach stdout. The host transports local
connection tickets, never browser content or CDP commands.
"""
import argparse
import contextlib
import fcntl
import json
import math
import os
from pathlib import Path
import re
import selectors
import select
import stat
import struct
import sys
import time
from urllib.parse import urlsplit
import uuid

MAX_FRAME = 1024 * 1024
MAX_RECORD = 16 * 1024
MAX_CONNECTIONS = 128
HOST_NAME = 'com.macvoicecompanion.browser'
ID = re.compile(r'[a-p]{32}\Z')
TOKEN = re.compile(r'[A-Za-z0-9_-]{43}\Z')


class InvalidRecord(ValueError):
    pass


def absolute(value):
    if not isinstance(value, str) or not value or '\0' in value or not Path(value).is_absolute():
        raise InvalidRecord('absolute_path_required')
    return Path(value)


def identifier(value):
    try:
        return isinstance(value, str) and str(uuid.UUID(value)) == value
    except (ValueError, AttributeError):
        return False


def directory(path):
    path = absolute(str(path))
    value = path.lstat()
    if not stat.S_ISDIR(value.st_mode) or value.st_uid != os.getuid() or value.st_mode & 0o077:
        raise InvalidRecord('private_directory_required')
    return path


def read_private(path, limit=MAX_RECORD):
    # Open the checked inode directly: replacement/symlink races cannot redirect
    # an already-open descriptor to another file.
    fd = os.open(str(path), os.O_RDONLY | os.O_NOFOLLOW)
    try:
        value = os.fstat(fd)
        if not stat.S_ISREG(value.st_mode) or value.st_uid != os.getuid() or value.st_mode & 0o077 or value.st_size > limit:
            raise InvalidRecord('private_record_required')
        data = bytearray()
        while len(data) <= limit:
            chunk = os.read(fd, min(65536, limit + 1 - len(data)))
            if not chunk:
                break
            data.extend(chunk)
        if len(data) > limit:
            raise InvalidRecord('record_too_large')
        result = json.loads(data)
        if not isinstance(result, dict):
            raise InvalidRecord('object_required')
        return result
    finally:
        os.close(fd)


def config(path):
    path = absolute(str(path))
    directory(path.parent)
    value = read_private(path)
    if type(value.get('version')) is not int or value['version'] != 1 or not isinstance(value.get('extensionId'), str) or not ID.fullmatch(value['extensionId']):
        raise InvalidRecord('invalid_configuration')
    root = directory(absolute(value.get('root')))
    if root.resolve() != path.parent.resolve():
        raise InvalidRecord('configuration_root_mismatch')
    paired = value.get('pairedProfileId')
    until = value.get('pairingUntil')
    if paired is not None and not identifier(paired):
        raise InvalidRecord('invalid_profile')
    if isinstance(until, bool) or not isinstance(until, (int, float)) or not math.isfinite(until) or until < 0:
        raise InvalidRecord('invalid_pairing_interval')
    return value


def check_sender(value, origin):
    if origin != 'chrome-extension://' + value['extensionId'] + '/':
        raise InvalidRecord('sender_mismatch')


@contextlib.contextmanager
def configuration_lock(root):
    path = root / 'pairing.lock'
    fd = os.open(str(path), os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        value = os.fstat(fd)
        if not stat.S_ISREG(value.st_mode) or value.st_uid != os.getuid() or value.st_mode & 0o077:
            raise InvalidRecord('invalid_pairing_lock')
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        os.close(fd)


def replace_private(path, value):
    temporary = path.parent / ('.' + path.name + '-' + str(uuid.uuid4()))
    fd = os.open(str(temporary), os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600)
    try:
        data = (json.dumps(value, sort_keys=True, indent=2) + '\n').encode()
        with os.fdopen(fd, 'wb') as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(str(temporary), str(path))
    finally:
        try:
            temporary.unlink()
        except FileNotFoundError:
            pass


def pair(path, origin, profile, now=None):
    if not identifier(profile):
        return 'invalid_request'
    root = directory(absolute(str(path)).parent)
    with configuration_lock(root):
        value = config(path)
        check_sender(value, origin)
        if value['pairedProfileId'] == profile:
            return 'paired'
        if value['pairedProfileId'] is not None:
            return 'profile_mismatch'
        if value['pairingUntil'] <= (time.time() if now is None else now):
            return 'pairing_closed'
        value['pairedProfileId'] = profile
        value['pairingUntil'] = 0
        replace_private(path, value)
        return 'paired'


def connections(value):
    root = directory(absolute(value['root']))
    records = root / 'connections'
    try:
        directory(records)
    except FileNotFoundError:
        return []
    result = []
    # Never remove another process's registration. PID liveness is a filter,
    # not authority; private ticket validation and relay authentication remain.
    for path in sorted(records.iterdir())[:MAX_CONNECTIONS]:
        try:
            if path.suffix != '.json' or not identifier(path.stem):
                continue
            item = read_private(path)
            if type(item.get('version')) is not int or item['version'] != 1 or item.get('id') != path.stem or item.get('extensionId') != value['extensionId']:
                continue
            if not isinstance(item.get('secret'), str) or not TOKEN.fullmatch(item['secret']):
                continue
            pid = item.get('pid')
            if isinstance(pid, bool) or not isinstance(pid, int) or pid <= 0:
                continue
            os.kill(pid, 0)
            endpoint = item.get('endpoint')
            if not isinstance(endpoint, str) or len(endpoint) > 256:
                continue
            parsed = urlsplit(endpoint)
            if parsed.scheme != 'ws' or parsed.hostname != '127.0.0.1' or parsed.username is not None or parsed.password is not None or parsed.query or parsed.fragment or not parsed.port or not 1 <= parsed.port <= 65535:
                continue
            if not re.fullmatch(r'/extension/[A-Za-z0-9_-]{43}', parsed.path):
                continue
            result.append({'id': item['id'], 'endpoint': endpoint, 'secret': item['secret']})
        except (OSError, ValueError, TypeError, KeyError, UnicodeError):
            continue
    return result


def packet(value):
    data = json.dumps(value, separators=(',', ':')).encode()
    if len(data) > MAX_FRAME:
        raise InvalidRecord('frame_too_large')
    return struct.pack('<I', len(data)) + data


class Host:
    def __init__(self, path, origin):
        self.path = absolute(str(path))
        self.origin = origin
        value = config(self.path)
        check_sender(value, origin)
        self.profile = None
        self.last = None

    def status(self, code):
        return {'type': 'status', 'code': code}

    def receive(self, message):
        if not isinstance(message, dict) or set(message) - {'type', 'version', 'profileId'}:
            return [self.status('invalid_request')]
        version = message.get('version', 1)
        if message.get('type') not in ('hello', 'pair') or type(version) is not int or version != 1 or not identifier(message.get('profileId')):
            return [self.status('invalid_request')]
        profile = message['profileId']
        if self.profile is not None and profile != self.profile:
            return [self.status('profile_mismatch')]
        self.profile = profile
        if message['type'] == 'pair':
            outcome = pair(self.path, self.origin, profile)
            self.last = None
            return [self.status(outcome)] + self.poll()
        self.last = None
        return self.poll()

    def poll(self):
        if self.profile is None:
            return []
        value = config(self.path)
        check_sender(value, self.origin)
        if value['pairedProfileId'] is None:
            result = self.status('not_paired')
        elif value['pairedProfileId'] != self.profile:
            result = self.status('profile_mismatch')
        else:
            result = {'type': 'connections', 'version': 1, 'profileId': self.profile, 'connections': connections(value)}
        if result == self.last:
            return []
        self.last = result
        return [result]


class RegistryWakeup:
    """macOS change hints only; Host.poll still validates all authority/tickets.

    Keep the periodic scan for unavailable/dropped notifications, replaced
    directories and PID death (which need not change directory contents).
    """
    def __init__(self, host):
        self.host = host
        self.queue = select.kqueue()
        self.watches = {}

    def refresh(self):
        value = config(self.host.path)
        root = absolute(value['root'])
        desired = {root, root / 'connections'}
        for path in list(self.watches):
            if path not in desired:
                os.close(self.watches.pop(path)[0])
        for path in desired:
            try:
                metadata = path.lstat()
                identity = (metadata.st_dev, metadata.st_ino)
                if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != os.getuid() or metadata.st_mode & 0o077:
                    raise OSError('Private watch directory unavailable')
                if path in self.watches and self.watches[path][1] == identity:
                    continue
                if path in self.watches:
                    os.close(self.watches.pop(path)[0])
                fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
                try:
                    actual = os.fstat(fd)
                    if (actual.st_dev, actual.st_ino) != identity:
                        raise OSError('Watch directory changed')
                    notes = select.KQ_NOTE_WRITE | select.KQ_NOTE_RENAME | select.KQ_NOTE_DELETE | select.KQ_NOTE_REVOKE | select.KQ_NOTE_ATTRIB
                    self.queue.control([select.kevent(fd, filter=select.KQ_FILTER_VNODE, flags=select.KQ_EV_ADD | select.KQ_EV_CLEAR, fflags=notes)], 0, 0)
                except BaseException:
                    os.close(fd)
                    raise
                self.watches[path] = (fd, identity)
            except OSError:
                if path in self.watches:
                    os.close(self.watches.pop(path)[0])

    def drain(self):
        self.queue.control(None, 16, 0)

    def close(self):
        for fd, _ in self.watches.values():
            os.close(fd)
        self.watches.clear()
        self.queue.close()


def serve(host, incoming, outgoing, interval=1.0):
    selector = selectors.DefaultSelector()
    selector.register(incoming, selectors.EVENT_READ, 'input')
    wakeup = None
    if hasattr(select, 'kqueue'):
        try:
            wakeup = RegistryWakeup(host)
            selector.register(wakeup.queue.fileno(), selectors.EVENT_READ, 'registry')
        except OSError:
            if wakeup is not None:
                wakeup.close()
            wakeup = None
    def disable_wakeup():
        nonlocal wakeup
        if wakeup is not None:
            selector.unregister(wakeup.queue.fileno())
            wakeup.close()
            wakeup = None

    buffered = bytearray()
    try:
        while True:
            if wakeup is not None:
                try:
                    wakeup.refresh()
                except OSError:
                    disable_wakeup()
            ready = selector.select(interval)
            for key, _ in ready:
                if key.data == 'registry':
                    try:
                        wakeup.drain()
                    except OSError:
                        disable_wakeup()
                    continue
                chunk = os.read(incoming.fileno(), 65536)
                if not chunk:
                    # A partial message is invalid and never becomes a request.
                    if buffered:
                        outgoing.write(packet(host.status('invalid_request')))
                        outgoing.flush()
                    return
                buffered.extend(chunk)
                while len(buffered) >= 4:
                    size = struct.unpack('<I', buffered[:4])[0]
                    if size == 0 or size > MAX_FRAME:
                        outgoing.write(packet(host.status('invalid_request')))
                        outgoing.flush()
                        return
                    if len(buffered) < size + 4:
                        break
                    data = bytes(buffered[4:size + 4])
                    del buffered[:size + 4]
                    try:
                        messages = host.receive(json.loads(data))
                    except (ValueError, TypeError, UnicodeError):
                        messages = [host.status('invalid_request')]
                    for message in messages:
                        outgoing.write(packet(message))
                    outgoing.flush()
            for message in host.poll():
                outgoing.write(packet(message))
                outgoing.flush()
    finally:
        selector.close()
        if wakeup is not None:
            wakeup.close()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--config', type=Path, default=Path.home() / 'Library/Application Support/CompanionComputerUse/browser-pairing/config.json')
    parser.add_argument('origin')
    args = parser.parse_args()
    serve(Host(args.config, args.origin), sys.stdin.buffer, sys.stdout.buffer)


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, TypeError, KeyError, UnicodeError):
        # Closed-vocabulary frame only: exception text can contain private paths
        # or a connection ticket. No diagnostic is copied to stdout/stderr.
        try:
            sys.stdout.buffer.write(packet({'type': 'status', 'code': 'invalid_request'}))
            sys.stdout.buffer.flush()
        except OSError:
            pass
        sys.exit(1)
