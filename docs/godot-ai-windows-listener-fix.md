# Godot AI Plugin — Windows `listener_pid` Timeout Fix

**Date:** 2026-12-28  
**Plugin version patched:** `v4.6.7`  
**File modified:** `addons/godot_ai/utils/port_resolver.gd` (`windows_listener_snapshot`)

## Symptom

After restarting Godot, the **Godot AI** dock stays stuck on:

- `Starting server...` / `Waiting for the managed server capability record.`

After the 3-minute proof timeout (`DEFAULT_PROVE_TIMEOUT_MS = 180_000`), Godot Output prints:

```text
MCP | server start blocked: The managed server proof timed out at listener_pid.
```

All earlier proof steps pass (`capability_record`, `capability_pair`, `authenticated_status`, version compatibility, and `pid_file`).

## Root Cause

On this Windows machine, listening TCP sockets can report a raw CIM `State` value of `0` (displayed as blank) instead of `Listen` (`2`). Because of this:

1. `netstat -ano` omits listening sockets such as `127.0.0.1:8642` (HTTP) and `127.0.0.1:9500` (WebSocket) from `LISTENING` lines, even though they are active and responding.
2. `Get-NetTCPConnection -LocalPort 8642,9500` returns:
   - `RemoteAddress`: `0.0.0.0`
   - `RemotePort`: `0`
   - `State`: *(blank)*
   - `CimInstanceProperties['State'].Value`: `0`
   - `OwningProcess`: `<server PID>`
3. In `addons/godot_ai/utils/port_resolver.gd`, the original `windows_listener_snapshot()`:
   - Returned early as soon as `netstat -ano` succeeded (`snapshot.known == true`), even though ports `8642`/`9500` were missing.
   - Only filtered PowerShell results with `$_.State -eq 'Listen'`, which excluded `State = 0` sockets.

As a result, `PortResolver.find_all_pids_on_port(8642)` returned an empty array, and `server_lifecycle.gd` timed out waiting for `listener_pid`.

*(Likely cause of `RawState = 0` on Windows: a VPN/firewall/antivirus WFP network driver or a Windows TCP stack quirk.)*

## Patch Applied

Updated `windows_listener_snapshot()` in `addons/godot_ai/utils/port_resolver.gd` to:

1. Still run `netstat -ano` as before.
2. Always run the PowerShell `Get-NetTCPConnection` fallback and include sockets matching:
   ```powershell
   $_.State -eq 'Listen' -or ($_.RemotePort -eq 0 -and $_.OwningProcess -gt 0 -and [int]$_.CimInstanceProperties['State'].Value -eq 0)
   ```
3. Merge any discovered listeners into `snapshot.listeners` (or return `ps_snapshot` directly if `netstat` failed).

### After Updating the Godot AI Plugin

Plugin updates overwrite `addons/godot_ai/utils/port_resolver.gd`. If `timed out at listener_pid` re-occurs after an update, re-apply this replacement inside `static func windows_listener_snapshot(...)`:

```gdscript
static func windows_listener_snapshot(trace: Callable = Callable()) -> Dictionary:
	var output: Array = []
	_trace(trace, "netstat")
	var code := OS.execute("netstat", ["-ano"], output, true)
	var snapshot := windows_snapshot_from_netstat(code, output)
	## On some Windows setups, listening sockets report raw MIB_TCP_STATE = 0
	## (blank State) and are omitted from `netstat -ano` LISTENING rows.
	## Merge PowerShell Get-NetTCPConnection results including those rows.
	_trace(trace, "powershell")
	output.clear()
	var script := "$ErrorActionPreference='Stop'; try { $listeners = @(Get-NetTCPConnection -ErrorAction Stop | Where-Object { $_.State -eq 'Listen' -or ($_.RemotePort -eq 0 -and $_.OwningProcess -gt 0 -and [int]$_.CimInstanceProperties['State'].Value -eq 0) } | Select-Object LocalPort,OwningProcess); ConvertTo-Json -Compress -Depth 3 -InputObject @{ listeners = $listeners }; exit 0 } catch { exit 1 }"
	code = execute_windows_powershell(script, output)
	var ps_snapshot := windows_snapshot_from_powershell(code, output)
	if not snapshot.known:
		return ps_snapshot
	if ps_snapshot.known:
		for port in ps_snapshot.listeners:
			for pid in ps_snapshot.listeners[port]:
				_record_windows_listener(snapshot.listeners, int(port), int(pid), snapshot.unattributed)
	return snapshot
```

## Quick Verification Command

To confirm whether Windows is still reporting `State = 0` for the Godot AI ports:

```powershell
Get-NetTCPConnection -LocalPort 8642,9500 | ForEach-Object {
    [pscustomobject]@{
        LocalPort     = $_.LocalPort
        RemoteAddress = $_.RemoteAddress
        RemotePort    = $_.RemotePort
        State         = $_.State
        RawState      = $_.CimInstanceProperties['State'].Value
        OwningProcess = $_.OwningProcess
    }
} | Format-Table -AutoSize
```
