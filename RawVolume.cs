using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

public sealed class RawVolume : IDisposable
{
    public const int Block = 1024 * 1024;
    private readonly SafeFileHandle handle;
    private readonly IntPtr buffer;
    private readonly byte[] expected = new byte[Block];
    private readonly byte[] actual = new byte[Block];
    private bool locked;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint creation, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool DeviceIoControl(SafeFileHandle h, uint code, IntPtr input, uint inputSize, IntPtr output, uint outputSize, out uint returned, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool SetFilePointerEx(SafeFileHandle h, long offset, out long position, uint method);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool WriteFile(SafeFileHandle h, IntPtr data, uint length, out uint written, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool ReadFile(SafeFileHandle h, IntPtr data, uint length, out uint read, IntPtr overlapped);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool FlushFileBuffers(SafeFileHandle h);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr VirtualAlloc(IntPtr address, UIntPtr size, uint allocation, uint protect);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool VirtualFree(IntPtr address, UIntPtr size, uint freeType);

    private static void Check(bool success, string action)
    {
        if (!success) throw new Win32Exception(Marshal.GetLastWin32Error(), action);
    }

    public RawVolume(char letter)
    {
        if (letter < 'A' || letter > 'Z') throw new ArgumentException("Invalid drive letter.");
        buffer = VirtualAlloc(IntPtr.Zero, (UIntPtr)Block, 0x3000, 0x04);
        if (buffer == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "Allocate buffer");
        try {
            handle = CreateFile(@"\\.\" + letter + ":", 0xC0000000, 3, IntPtr.Zero, 3, 0xA0000000, IntPtr.Zero);
            if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error(), "Open volume");
            uint returned;
            Check(DeviceIoControl(handle, 0x90018, IntPtr.Zero, 0, IntPtr.Zero, 0, out returned, IntPtr.Zero), "Lock volume");
            locked = true;
        } catch {
            if (handle != null) handle.Dispose();
            VirtualFree(buffer, UIntPtr.Zero, 0x8000);
            throw;
        }
    }

    private void Seek(long offset)
    {
        long position;
        Check(SetFilePointerEx(handle, offset, out position, 0), "Seek");
        if (position != offset) throw new IOException("Unexpected seek position.");
    }

    private void Fill(int seed)
    {
        new Random(seed).NextBytes(expected);
    }

    public void Write(long block, int seed)
    {
        Fill(seed);
        Marshal.Copy(expected, 0, buffer, Block);
        Seek(checked(block * Block));
        uint count;
        Check(WriteFile(handle, buffer, Block, out count, IntPtr.Zero), "Write");
        if (count != Block) throw new IOException("Short write.");
    }

    public void Flush()
    {
        Check(FlushFileBuffers(handle), "Flush");
    }

    public bool Matches(long block, int seed)
    {
        Seek(checked(block * Block));
        uint count;
        Check(ReadFile(handle, buffer, Block, out count, IntPtr.Zero), "Read");
        if (count != Block) throw new IOException("Short read.");
        Marshal.Copy(buffer, actual, 0, Block);
        Fill(seed);
        for (int i = 0; i < Block; i++) if (actual[i] != expected[i]) return false;
        return true;
    }

    public void Dispose()
    {
        try {
            if (locked) {
                uint returned;
                Check(DeviceIoControl(handle, 0x9001c, IntPtr.Zero, 0, IntPtr.Zero, 0, out returned, IntPtr.Zero), "Unlock volume");
                locked = false;
            }
        } finally {
            handle.Dispose();
            VirtualFree(buffer, UIntPtr.Zero, 0x8000);
        }
    }
}
