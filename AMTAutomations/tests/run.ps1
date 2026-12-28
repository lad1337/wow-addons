# Runs the tests outside the game: tests\*.lua in a real Lua, with a pretend game client
# (stub.lua) around Advanced Market Tool's own files and this addon's.
# Needs a 64-bit Lua 5.4 DLL; Wireshark comes with one.   powershell -File tests\run.ps1
param([string]$Lua = "C:\Program Files\Wireshark\lua54.dll")
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices; using System.Text;
public static class LuaRun {
  [DllImport("kernel32", CharSet=CharSet.Unicode, SetLastError=true)] static extern IntPtr LoadLibrary(string p);
  [DllImport("lua54", CallingConvention=CallingConvention.Cdecl)] static extern IntPtr luaL_newstate();
  [DllImport("lua54", CallingConvention=CallingConvention.Cdecl)] static extern void luaL_openlibs(IntPtr L);
  [DllImport("lua54", CallingConvention=CallingConvention.Cdecl)] static extern int luaL_loadfilex(IntPtr L, byte[] f, IntPtr mode);
  [DllImport("lua54", CallingConvention=CallingConvention.Cdecl)] static extern int lua_pcallk(IntPtr L, int a, int r, int h, IntPtr c, IntPtr k);
  [DllImport("lua54", CallingConvention=CallingConvention.Cdecl)] static extern IntPtr lua_pushstring(IntPtr L, byte[] s);
  [DllImport("lua54", CallingConvention=CallingConvention.Cdecl)] static extern IntPtr lua_tolstring(IntPtr L, int i, out UIntPtr n);
  [DllImport("lua54", CallingConvention=CallingConvention.Cdecl)] static extern void lua_close(IntPtr L);
  static byte[] Z(string s) { return Encoding.UTF8.GetBytes(s + "\0"); }
  public static string Run(string dll, string file, string arg) {
    if (LoadLibrary(dll) == IntPtr.Zero) return "FAIL: can't load " + dll;
    IntPtr L = luaL_newstate(); luaL_openlibs(L);
    int rc = luaL_loadfilex(L, Z(file), IntPtr.Zero);
    if (rc == 0) { lua_pushstring(L, Z(arg)); rc = lua_pcallk(L, 1, 1, 0, IntPtr.Zero, IntPtr.Zero); }
    UIntPtr n; IntPtr p = lua_tolstring(L, -1, out n); string s = "";
    if (p != IntPtr.Zero) { byte[] b = new byte[(int)n]; Marshal.Copy(p, b, 0, b.Length); s = Encoding.UTF8.GetString(b); }
    lua_close(L); return (rc == 0 ? "" : "FAIL: ") + s;
  }
}
"@
$addons = (Split-Path -Parent (Split-Path -Parent $here)) -replace '\\', '/'
$out = [LuaRun]::Run($Lua, "$here\test.lua", $addons)
$out
if ($out -cmatch 'FAIL') { exit 1 }
