#!/usr/bin/env python3
"""Exact-run read-only header inspection; no extraction or native execution."""
import hashlib
import io
import json
from pathlib import Path
import signal
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
from types import SimpleNamespace
import zipfile

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent / 'Scripts'))
import ci_swift_test_native as native

ZIP_BYTES = 1092282141
ZIP_SHA256 = '67557ec347e18b9fbf09f33ed3ed95146f69b2633ba33313e65acd4be49faa41'
MANIFEST_SHA256 = '4e175017a0d80bde4f04ba3a215b71897e20fd7b877734b066e781da60202195'
ARCHIVE_SHA256 = '4e3c508a8def9ea525ad3a188a58f093ad5ee9d91ac553167a0144bfe0d6db46'


def interrupted(signum, frame):
    raise SystemExit(128 + signum)


for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGALRM):
    signal.signal(sig, interrupted)


class SparseView(io.BytesIO):
    def __init__(self, ranges):
        self.ranges = ranges
        self.position = 0
    def read(self, count):
        for at, data in self.ranges:
            if at <= self.position < at + len(data):
                result = data[self.position-at:self.position-at+count]
                if len(result) != count:
                    raise ValueError('header view exceeds recorded bytes')
                self.position += count
                return result
        raise ValueError('header view missing range')
    def seek(self, offset, whence=0):
        assert whence == 0
        self.position = offset
    def __enter__(self):
        return self
    def __exit__(self, *args):
        pass


def inspect(content, size):
    prefix = content.read(min(size, 32))
    if prefix[:4] not in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf', b'\xcf\xfa\xed\xfe'):
        return None
    ranges = []
    result = {'file_bytes':size, 'prefix_hex':prefix.hex(), 'slices':[]}
    position = len(prefix)
    if prefix[:4] in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
        wide = prefix[:4] == b'\xca\xfe\xba\xbf'
        count = struct.unpack_from('>I', prefix, 4)[0]
        assert 0 < count <= 32
        end = 8 + count * (32 if wide else 20)
        prefix += content.read(max(0, end - len(prefix)))
        position = len(prefix)
        result['fat_table_hex'] = prefix[:end].hex()
        for index in range(count):
            at = 8 + index * (32 if wide else 20)
            cpu, subtype = struct.unpack_from('>II', prefix, at)
            offset, length = struct.unpack_from('>QQ' if wide else '>II', prefix, at + 8)
            result['slices'].append({'cpu':cpu, 'subtype':subtype, 'offset':offset, 'bytes':length})
        ranges.append((0, prefix))
        for entry in sorted(result['slices'], key=lambda entry:entry['offset']):
            offset = entry['offset']
            assert position <= offset <= size and offset + entry['bytes'] <= size
            while position < offset:
                data = content.read(min(1024 ** 2, offset-position))
                assert data
                position += len(data)
            header = content.read(min(entry['bytes'], 32))
            position += len(header)
            entry['header_hex'] = header.hex()
            entry['archive'] = header.startswith(b'!<arch>\n')
            if header[:4] == b'\xcf\xfa\xed\xfe' and len(header) == 32:
                _, cpu, subtype, kind, commands, command_bytes, flags, reserved = struct.unpack('<8I', header)
                entry.update(header_cpu=cpu, header_subtype=subtype, kind=kind)
                assert commands <= 4096 and command_bytes <= 1024 ** 2
                assert 32 + command_bytes <= entry['bytes']
                commands = content.read(command_bytes)
                assert len(commands) == command_bytes
                position += len(commands)
                ranges.append((offset, header + commands))
    else:
        _, cpu, subtype, kind, commands, command_bytes, flags, reserved = struct.unpack('<8I', prefix)
        result.update(cpu=cpu, subtype=subtype, kind=kind)
        if kind not in (2, 6, 7, 8):
            return None
        assert command_bytes <= 1024 ** 2
        commands = content.read(command_bytes)
        assert len(commands) == command_bytes
        ranges.append((0, prefix + commands))
    path = SimpleNamespace(stat=lambda:SimpleNamespace(st_size=size), open=lambda mode:SparseView(ranges))
    try:
        parsed = native.macho(path)
        result['parser'] = 'loadable' if parsed else 'not-loadable'
        result['parsed'] = parsed
    except native.UnsupportedRuntime as error:
        result['parser'] = str(error)
    return result


class HashReader:
    def __init__(self, source):
        self.source = source
        self.digest = hashlib.sha256()
    def read(self, count=-1):
        data = self.source.read(count)
        self.digest.update(data)
        return data


started = time.monotonic()
signal.alarm(300)
try:
    with tempfile.TemporaryDirectory(prefix='.artifact-fat-read-', dir=ROOT) as scratch:
        target = Path(scratch) / 'compiled.zip'
        process = subprocess.Popen(['gh','api','repos/Jones-Systems/CodexBar/actions/artifacts/12573057357/zip'],
                                   stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        digest, total = hashlib.sha256(), 0
        try:
            with target.open('xb') as output:
                while chunk := process.stdout.read(1024 ** 2):
                    total += len(chunk)
                    assert total <= ZIP_BYTES
                    output.write(chunk)
                    digest.update(chunk)
            assert process.wait(timeout=30) == 0 and total == ZIP_BYTES and digest.hexdigest() == ZIP_SHA256
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=10)
            process.stdout.close()
        print('Exact artifact ZIP integrity verified; streaming fat/header views only.', flush=True)
        images, entries, bytes_seen = {}, 0, 0
        with zipfile.ZipFile(target) as outer:
            assert sorted(outer.namelist()) == ['build.tar.gz','manifest.json']
            assert outer.getinfo('manifest.json').file_size < 16 * 1024 ** 2
            encoded = outer.read('manifest.json')
            assert hashlib.sha256(encoded).hexdigest() == MANIFEST_SHA256
            manifest = json.loads(encoded)
            assert manifest['archive_sha256'] == ARCHIVE_SHA256
            assert manifest['archive_bytes'] == 1091454171
            assert manifest['identity']['run_id'] == '40125346131' and manifest['identity']['run_attempt'] == '1'
            with outer.open('build.tar.gz') as compressed:
                reader = HashReader(compressed)
                with tarfile.open(fileobj=reader, mode='r|gz') as archive:
                    for member in archive:
                        entries += 1
                        bytes_seen += member.size
                        assert entries <= manifest['entries'] and bytes_seen <= manifest['payload_bytes']
                        if member.isreg():
                            with archive.extractfile(member) as content:
                                image = inspect(content, member.size)
                                if image is not None:
                                    images[member.name] = image
                while reader.read(1024 ** 2):
                    pass
                assert reader.digest.hexdigest() == ARCHIVE_SHA256
            assert entries == manifest['entries'] and bytes_seen == manifest['payload_bytes']
        result = {'schema':'codexbar.compiled-fat-layout/v1','artifact_id':12573057357,
                  'source_revision':manifest['identity']['source_revision'], 'artifact_zip_sha256':ZIP_SHA256,
                  'manifest_sha256':MANIFEST_SHA256,'archive_sha256':ARCHIVE_SHA256,
                  'entries':entries,'payload_bytes':bytes_seen,'images':images,
                  'native_runtime':manifest['native_runtime'], 'seconds':time.monotonic()-started,
                  'limitations':['Read-only binary headers; no extraction or native execution.',
                                 'Selected external Xcode/system tools are not included in the archive.']}
        (ROOT / 'fat-layout-run40125346131.json').write_text(json.dumps(result,sort_keys=True,indent=2)+'\n')
        print(json.dumps({'images':len(images),'fat_files':sum(bool(data['slices']) for data in images.values()),
                          'rejected':{name:data for name,data in images.items() if data['parser'] not in ('loadable','not-loadable')},
                          'seconds':result['seconds']},sort_keys=True),flush=True)
    assert not Path(scratch).exists()
    print('Owned exact artifact scratch removed and absence verified.',flush=True)
finally:
    signal.alarm(0)
