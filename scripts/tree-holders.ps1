# tree-holders.ps1: what may hold a directory tree open on Windows, for a
# rename or delete of it that Windows refused (b15-release F73).
# RZ_TREE names the tree, in Windows' form. What stops a rename or delete
# of a tree is a file of it held open without delete sharing, or a
# process whose current directory is in it; a running exe or a loaded
# DLL does not (Server 2025 and Windows 11 ARM64). So it prints, in this
# order: the processes that hold a file of the tree open (the Restart
# Manager), first, as such a holder can be gone within seconds; the
# processes that run from the tree, load a module from it or name it on
# their command line; the processes started in the last 10 minutes,
# with their parents and command lines (a current directory shows
# nowhere, but a leftover child shows there); and Microsoft Defender's
# state. A .NET-only assembly loaded with LoadFile is not listed as a
# module (R's DLLs are native and are).
# Report only: exits 0 whatever it finds.
$ErrorActionPreference = 'Continue'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding $false } catch {}
$tree = $env:RZ_TREE
if (-not $tree) { 'holders: RZ_TREE is not set'; exit 0 }
$long = [System.IO.Path]::GetFullPath($tree).TrimEnd('\') + '\'
# The 8.3 form too: R and cmd.exe often start programs by it
# (C:\Users\RUNNER~1\...), and a module's path is then that form.
$short = $long
try {
  $short = (New-Object -ComObject Scripting.FileSystemObject).GetFolder($long).ShortPath.TrimEnd('\') + '\'
} catch {}
"holders: tree $long" + $(if ($short -ne $long) { " (8.3: $short)" } else { '' })
# The Restart Manager (rstrtmgr.dll, in every Windows) names the
# processes that hold any of the given files open. RmGetList is asked
# again while the list grows between its calls (ERROR_MORE_DATA, 234).
try {
  Add-Type -ErrorAction Stop -TypeDefinition @'
using System; using System.Runtime.InteropServices; using System.Collections.Generic;
public static class RzRm {
  [StructLayout(LayoutKind.Sequential)] struct UP { public int Pid; public System.Runtime.InteropServices.ComTypes.FILETIME Start; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct PI { public UP P;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string App;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string Svc;
    public int Type; public uint Status; public uint Session; [MarshalAs(UnmanagedType.Bool)] public bool Restartable; }
  [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmStartSession(out uint h, int f, string key);
  [DllImport("rstrtmgr.dll")] static extern int RmEndSession(uint h);
  [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)] static extern int RmRegisterResources(uint h, uint nf, string[] f, uint na, IntPtr a, uint ns, string[] s);
  [DllImport("rstrtmgr.dll")] static extern int RmGetList(uint h, out uint need, ref uint n, [In, Out] PI[] info, ref uint why);
  public static string[] Holders(string[] files) {
    uint h; var r = new List<string>();
    int rc = RmStartSession(out h, 0, Guid.NewGuid().ToString("N"));
    if (rc != 0) { r.Add("error: RmStartSession " + rc); return r.ToArray(); }
    try {
      rc = RmRegisterResources(h, (uint)files.Length, files, 0, IntPtr.Zero, 0, null);
      if (rc != 0) { r.Add("error: RmRegisterResources " + rc); return r.ToArray(); }
      uint need = 0, n = 0, why = 0;
      PI[] info = null;
      rc = RmGetList(h, out need, ref n, null, ref why);
      for (int t = 0; rc == 234 && t < 5; t++) {
        info = new PI[need + 4]; n = (uint)info.Length;
        rc = RmGetList(h, out need, ref n, info, ref why);
      }
      if (rc == 0 && info != null) for (int i = 0; i < n; i++) r.Add("pid " + info[i].P.Pid + " " + info[i].App);
      if (rc != 0) r.Add("error: RmGetList " + rc);
    } finally { RmEndSession(h); }
    return r.ToArray();
  }
}
'@
  $files = @(Get-ChildItem -LiteralPath $long -Recurse -File -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
  # One path of 260 characters or more, in any spelling (\\?\ too),
  # makes RmRegisterResources fail (29) for all of them: those are left out.
  $asked = @($files | Where-Object { $_.Length -lt 260 })
  $open = @([RzRm]::Holders([string[]] $asked))
  $m = 0; $err = $false
  foreach ($l in $open) { if ($l -like 'error:*') { $err = $true; "open files: $l" } else { $m++; "open file holder: $l" } }
  $left = $files.Count - $asked.Count
  if ($left -gt 0) { "open files: $left path(s) of 260 or more characters not asked (the Restart Manager refuses them)" }
  if ($err) { "holders: the Restart Manager gave no answer for the tree's $($asked.Count) files" }
  else { "holders: $m process(es) hold one of the tree's $($asked.Count) files open (Restart Manager)" }
} catch { "open files: the Restart Manager query failed: $($_.Exception.Message)" }
$prefixes = @($long, $short) | Select-Object -Unique
function Test-Under([string] $p) {
  if (-not $p) { return $false }
  foreach ($x in $prefixes) {
    if ($p.StartsWith($x, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
  }
  return $false
}
function Test-Names([string] $s) {
  if (-not $s) { return $false }
  foreach ($x in $prefixes) {
    if ($s.IndexOf($x.TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
  }
  return $false
}
$procs = @()
$cmdlines = @{}
try {
  $procs = @(Get-CimInstance Win32_Process -ErrorAction Stop)
  foreach ($c in $procs) { $cmdlines[[int]$c.ProcessId] = $c.CommandLine }
} catch { "holders: Win32_Process failed: $($_.Exception.Message)" }
$n = 0
foreach ($p in Get-Process) {
  $why = @()
  try { if (Test-Under $p.Path) { $why += "runs $($p.Path)" } } catch {}
  try {
    foreach ($m in $p.Modules) { if (Test-Under $m.FileName) { $why += "module $($m.FileName)" } }
  } catch {}
  $cl = $cmdlines[[int]$p.Id]
  if (Test-Names $cl) { $why += "command line $cl" }
  if ($why.Count -gt 0) {
    $n++
    $start = '?'
    try { $start = $p.StartTime.ToUniversalTime().ToString('HH:mm:ss.fff') } catch {}
    "holder: pid $($p.Id) $($p.ProcessName) started $start UTC: " + (($why | Select-Object -Unique) -join '; ')
  }
}
"holders: $n process(es) run from the tree, load a module from it or name it"
# A process whose current directory is in the tree stops a rename too,
# and Windows does not say which: the processes started in the last 10
# minutes show a leftover child (relocate-check.R runs R CMD SHLIB in
# <root>/relocate-shlib, so that chain starts there; verify-bundle.sh
# untars the .tar.xz with Rscript from <root>).
$since = (Get-Date).AddMinutes(-10)
$recent = @($procs | Where-Object { $_.CreationDate -and $_.CreationDate -ge $since } | Sort-Object CreationDate)
foreach ($c in ($recent | Select-Object -Last 60)) {
  $cl = "$($c.CommandLine)"
  if ($cl.Length -gt 300) { $cl = $cl.Substring(0, 300) + '...' }
  "recent: pid $($c.ProcessId) ppid $($c.ParentProcessId) $($c.Name) started $($c.CreationDate.ToUniversalTime().ToString('HH:mm:ss.fff')) UTC: $cl"
}
"holders: $($recent.Count) process(es) started in the last 10 minutes" + $(if ($recent.Count -gt 60) { ' (the last 60 shown)' } else { '' })
try {
  $s = Get-MpComputerStatus -ErrorAction Stop
  "defender: AMServiceEnabled=$($s.AMServiceEnabled) AMRunningMode=$($s.AMRunningMode) RealTimeProtectionEnabled=$($s.RealTimeProtectionEnabled) OnAccessProtectionEnabled=$($s.OnAccessProtectionEnabled) BehaviorMonitorEnabled=$($s.BehaviorMonitorEnabled) IsTamperProtected=$($s.IsTamperProtected)"
} catch { "defender: Get-MpComputerStatus failed: $($_.Exception.Message)" }
try {
  $x = (Get-MpPreference -ErrorAction Stop).ExclusionPath
  "defender: ExclusionPath=" + $(if ($x) { $x -join ';' } else { '(none or not readable)' })
} catch { "defender: Get-MpPreference failed: $($_.Exception.Message)" }
exit 0
