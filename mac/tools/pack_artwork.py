"""Package exact PNG images with built-in OS codecs; retain plain PNG when smaller."""
import argparse
import ctypes
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import struct
import subprocess
import sys
import zlib


def expanded_png(path, original):
    # The outer codec can match repeated frames across much longer distances than PNG's Deflate window.
    chunks = []
    at = 8
    while at < len(original):
        length, kind = struct.unpack_from('>I4s', original, at)
        chunks.append((kind, original[at+8:at+8+length]))
        at += length + 12
    header = chunks[0][1]
    pixels = None
    if header[8:] == bytes((8, 6, 0, 0, 0)):
        try:
            from PIL import Image
        except ImportError:
            pass
        else:
            with Image.open(path) as image:
                width, height = image.size
                stride = width * 4
                rgba = memoryview(image.convert('RGBA').tobytes())
                pixels = b''.join(b'\0' + rgba[i:i+stride] for i in range(0, height*stride, stride))
    if pixels is None:
        pixels = zlib.decompress(b''.join(data for kind, data in chunks if kind == b'IDAT'))
    idat = zlib.compress(pixels, 0)
    out = bytearray(original[:8])
    for kind, data in chunks:
        if kind == b'IDAT':
            if idat is None: continue
            data, idat = idat, None
        out.extend(struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(data, zlib.crc32(kind))))
    return out


def lzms(data):
    dll = ctypes.WinDLL('cabinet.dll', use_last_error=True)
    ptr, size = ctypes.c_void_p, ctypes.c_size_t
    dll.CreateCompressor.argtypes = [ctypes.c_uint32, ptr, ctypes.POINTER(ptr)]
    dll.Compress.argtypes = [ptr, ptr, size, ptr, size, ctypes.POINTER(size)]
    dll.CloseCompressor.argtypes = [ptr]
    handle, needed = ptr(), size()
    if not dll.CreateCompressor(5, None, ctypes.byref(handle)):
        raise ctypes.WinError(ctypes.get_last_error())
    try:
        if dll.Compress(handle,data,len(data),None,0,ctypes.byref(needed)) or ctypes.get_last_error()!=122:
            raise RuntimeError('Could not measure the LZMS output buffer')
        out = ctypes.create_string_buffer(needed.value)
        if not dll.Compress(handle,data,len(data),out,len(out),ctypes.byref(needed)):
            raise ctypes.WinError(ctypes.get_last_error())
        return out.raw[:needed.value]
    finally:
        dll.CloseCompressor(handle)


def pack(source, dest, windows, *, compress=True):
    dest.mkdir(parents=True, exist_ok=True)
    omit = {'master.png', 'white-master.png', 'golden-master.png', 'sesame-master.png'}
    if windows:
        omit.add('icon-master.png')  # The EXE already embeds its icon.
    suffix = '.lzms' if windows else '.lzma'
    def one(path):
        original = path.read_bytes()
        packed = None
        if compress and path.suffix=='.png' and len(original)>=4096:
            png = bytes(expanded_png(path, original))
            packed = lzms(png) if windows else subprocess.run(
                ['/usr/bin/compression_tool','-encode','-a','lzma'],input=png,capture_output=True,check=True).stdout
        if packed and len(packed)<len(original):
            output = dest/(path.name+suffix)
            output.write_bytes(packed)
        else:
            output = dest/path.name
            output.write_bytes(original)
        return output.name
    paths = [p for p in source.iterdir() if p.name not in omit
             and (p.suffix in ('.png', '.json') or
                  (not windows and p.name.startswith('head-pat-') and p.suffix == '.webp'))]
    with ThreadPoolExecutor(max_workers=3) as executor:
        expected = set(executor.map(one,paths))
    # Old builds may have stored the same image as an ordinary PNG.
    for old in dest.iterdir():
        if old.name.endswith(('.png','.png.lzma','.png.lzms')) and old.name not in expected:
            old.unlink()
    print('Packed',len(paths),'runtime resources')


if __name__ == '__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('source',type=Path);p.add_argument('dest',type=Path)
    p.add_argument('--windows-portable', action='store_true',
                   help='Stage the Windows runtime resources as plain PNGs for a portable ZIP.')
    args=p.parse_args()
    if args.source.resolve()==args.dest.resolve(): p.error('Choose a separate output directory')
    pack(args.source,args.dest,sys.platform=='win32' or args.windows_portable, compress=not args.windows_portable)
