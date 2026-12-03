using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;

namespace ShibaPeek {
    // The Windows Compression API supplies LZMS on every supported Windows version.
    internal static class PackedArtwork {
        [DllImport("cabinet.dll", SetLastError=true)]
        static extern bool CreateDecompressor(uint algorithm, IntPtr allocator, out IntPtr handle);
        [DllImport("cabinet.dll", SetLastError=true)]
        static extern bool Decompress(IntPtr handle, byte[] input, UIntPtr inputSize,
                                      [Out] byte[] output, UIntPtr capacity, out UIntPtr written);
        [DllImport("cabinet.dll")]
        static extern bool CloseDecompressor(IntPtr handle);

        public static byte[] Expand(byte[] input) {
            IntPtr handle;
            if (!CreateDecompressor(5, IntPtr.Zero, out handle)) throw new Win32Exception(Marshal.GetLastWin32Error());
            try {
                UIntPtr length;
                var sourceSize = (UIntPtr)(uint)input.Length;
                if (Decompress(handle, input, sourceSize, null, UIntPtr.Zero, out length) || Marshal.GetLastWin32Error()!=122)
                    throw new InvalidDataException("Invalid packed artwork.");
                if (length.ToUInt64()==0 || length.ToUInt64()>128*1024*1024) throw new InvalidDataException("Invalid artwork dimensions.");
                var raw = new byte[(int)length.ToUInt64()];
                UIntPtr written;
                if (!Decompress(handle,input,sourceSize,raw,length,out written) || written!=length)
                    throw new InvalidDataException("Could not unpack artwork.");
                return raw;
            } finally { CloseDecompressor(handle); }
        }
    }
}
