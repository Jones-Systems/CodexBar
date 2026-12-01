#!/usr/bin/env python3
"""Bounded read-only inspection of the exact failed run's compiled artifact."""
import hashlib
import json
from pathlib import Path
import signal
import struct
import subprocess
import tarfile
import tempfile
import time
import zipfile

ROOT = Path(__file__).resolve().parent
ZIP_BYTES = 1092261752
ZIP_SHA256 = '864ce77b3a1cf7a16d103775164fe3c299739dc448f29a151c5fe9cfb2e60874'
ARCHIVE_SHA256 = '5ab806efa71be7440e41a71d6ea499d2fa3d67ae5660df6ab4b22fbb5f2d587a'
MANIFEST_SHA256 = '4782a5774cc3652874b806c4ce8163e6f107a32010e0c5dbe8c48c482f80b794'


def interrupted(signum, frame):
    raise SystemExit(128 + signum)


for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
    signal.signal(sig, interrupted)


def inspect_image(content, size):
    prefix = content.read(min(size, 32))
    if len(prefix) < 4:
        return None
    offset, architecture = 0, None
    if prefix[:4] in (b'\xca\xfe\xba\xbe', b'\xca\xfe\xba\xbf'):
        wide = prefix[:4] == b'\xca\xfe\xba\xbf'
        count = struct.unpack_from('>I', prefix, 4)[0]
        if not 0 < count <= 32:
            raise ValueError('fat architecture budget')
        needed = 8 + count * (32 if wide else 20)
        prefix += content.read(max(0, needed - len(prefix)))
        slices = []
        for i in range(count):
            position = 8 + i * (32 if wide else 20)
            cpu, subtype = struct.unpack_from('>II', prefix, position)
            at, length = struct.unpack_from('>QQ' if wide else '>II', prefix, position + 8)
            slices.append({'cpu':cpu, 'subtype':subtype, 'offset':at, 'bytes':length})
        arm = [s for s in slices if s['cpu'] == 0x100000c]
        if not arm:
            return {'unsupported_slices':slices}
        arm.sort(key=lambda s:s['subtype'] & 0xffffff)
        offset = arm[0]['offset']
        if not len(prefix) <= offset <= 128 * 1024 * 1024 or offset + arm[0]['bytes'] > size:
            raise ValueError('fat slice offset budget')
        left = offset - len(prefix)
        while left:
            chunk = content.read(min(left, 1024 ** 2))
            if not chunk:
                raise ValueError('truncated fat slice')
            left -= len(chunk)
        prefix = content.read(32)
    if prefix[:4] != b'\xcf\xfa\xed\xfe':
        return None
    _, cpu, subtype, kind, count, commands, flags, reserved = struct.unpack('<8I', prefix)
    if kind not in (2, 6, 8):
        return None
    if cpu != 0x100000c:
        return {'unsupported_cpu':cpu, 'kind':kind}
    if count > 4096 or commands > 1024 ** 2 or offset + 32 + commands > size:
        raise ValueError('load command budget')
    data = content.read(commands)
    if len(data) != commands:
        raise ValueError('truncated commands')
    result = {'kind':kind,'cpu':cpu,'subtype':subtype,'dependencies':[],'rpaths':[],'special_commands':[]}
    cursor = 0
    for _ in range(count):
        command, length = struct.unpack_from('<II', data, cursor)
        if length < 8 or length % 4 or cursor + length > len(data):
            raise ValueError('invalid load command')
        if command in (0xc, 0x80000018, 0x8000001f, 0x80000023, 0x20, 0x8000001c, 0xe, 0x27):
            string_offset = struct.unpack_from('<I', data, cursor + 8)[0]
            if not 12 <= string_offset < length:
                raise ValueError('invalid command string')
            text = data[cursor + string_offset:cursor + length].split(b'\0',1)[0].decode('utf-8')
            if command == 0x8000001c:
                result['rpaths'].append(text)
            elif command == 0x27:
                result['special_commands'].append({'command':command,'value':text})
            else:
                result['dependencies'].append({'command':command,'path':text})
        cursor += length
    if cursor != len(data):
        raise ValueError('unconsumed command bytes')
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
with tempfile.TemporaryDirectory(prefix='.artifact-read-', dir=ROOT) as scratch:
    target = Path(scratch) / 'compiled.zip'
    process = subprocess.Popen(['gh','api','repos/Jones-Systems/CodexBar/actions/artifacts/12571152240/zip'], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    digest, total = hashlib.sha256(), 0
    try:
        with target.open('xb') as output:
            while chunk := process.stdout.read(1024 ** 2):
                total += len(chunk)
                if total > ZIP_BYTES or time.monotonic() - started > 300:
                    raise ValueError('bounded artifact download exceeded')
                output.write(chunk)
                digest.update(chunk)
        if process.wait(timeout=30) != 0 or total != ZIP_BYTES or digest.hexdigest() != ZIP_SHA256:
            raise ValueError('artifact ZIP integrity mismatch')
    finally:
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=10)
        process.stdout.close()
    print('Exact artifact ZIP integrity verified; inspecting headers without extracting binaries.', flush=True)
    images, entries, bytes_seen = {}, 0, 0
    with zipfile.ZipFile(target) as outer:
        if sorted(outer.namelist()) != ['build.tar.gz','manifest.json']:
            raise ValueError('unexpected artifact members')
        manifest_bytes = outer.read('manifest.json')
        if hashlib.sha256(manifest_bytes).hexdigest() != MANIFEST_SHA256:
            raise ValueError('manifest integrity mismatch')
        manifest = json.loads(manifest_bytes)
        with outer.open('build.tar.gz') as compressed:
            reader = HashReader(compressed)
            with tarfile.open(fileobj=reader, mode='r|gz') as archive:
                for member in archive:
                    entries += 1
                    bytes_seen += member.size
                    if entries > manifest['entries'] or bytes_seen > manifest['payload_bytes']:
                        raise ValueError('tar inventory budget mismatch')
                    if member.isreg():
                        with archive.extractfile(member) as content:
                            image = inspect_image(content, member.size)
                            if image:
                                images[member.name] = image
            while reader.read(1024 ** 2):
                pass
            if reader.digest.hexdigest() != ARCHIVE_SHA256:
                raise ValueError('archive integrity mismatch')
        if entries != manifest['entries'] or bytes_seen != manifest['payload_bytes']:
            raise ValueError('tar inventory differs')
    result = {'schema':'codexbar.compiled-native-runtime-inspection/v1','artifact_id':12571152240,
              'source_revision':manifest['identity']['source_revision'], 'artifact_zip_sha256':ZIP_SHA256,
              'manifest_sha256':MANIFEST_SHA256,'archive_sha256':ARCHIVE_SHA256,
              'entries':entries,'payload_bytes':bytes_seen,'images':images,
              'seconds':time.monotonic() - started,
              'limitations':['Static Mach-O headers only; no native code or loader was executed.','External runtime files require actual hosted fingerprinting before mixed-image activation.']}
    (ROOT / 'native-load-commands.json').write_text(json.dumps(result,indent=2,sort_keys=True)+'\n')
    for name, image in images.items():
        print(json.dumps({'path':name,**image},sort_keys=True))
print('Owned download scratch removed; durable header evidence only.', flush=True)
