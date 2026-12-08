param([Parameter(Mandatory = $true)][int]$ProcessId)

Add-Type @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class EmbeddedVideoWindows {
  public delegate bool EnumProc(IntPtr handle, IntPtr parameter);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc callback, IntPtr parameter);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr handle);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr handle, out uint pid);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr handle, StringBuilder text, int max);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr handle, StringBuilder text, int max);
  public static string[] List(uint pid) {
    var windows = new List<string>();
    EnumWindows((handle, parameter) => {
      uint owner;
      GetWindowThreadProcessId(handle, out owner);
      if (owner == pid && IsWindowVisible(handle)) {
        var title = new StringBuilder(512);
        var className = new StringBuilder(256);
        GetWindowText(handle, title, title.Capacity);
        GetClassName(handle, className, className.Capacity);
        windows.Add(handle.ToInt64() + "|" + className + "|" + title);
      }
      return true;
    }, IntPtr.Zero);
    return windows.ToArray();
  }
}
'@

ConvertTo-Json -InputObject @([EmbeddedVideoWindows]::List($ProcessId)) -Compress
