# butler-archive.ps1 -: archive one finished task's working files. MOVE ONLY, never deletes. ASCII only (PS 5.1, no BOM).
# Moves, for task T-xxx:
#   coordination\status\T-xxx*          -> coordination\status_archive\
#   coordination\replies\T-xxx-*        -> coordination\replies_archive\
#   tmp\primer-T-xxx-*                  -> tmp\_archive\
# (T-xxx* is matched on the task id only: T-7 never matches T-70 or T-7a.)
#   -Task T-xxx   required
#   -Apply        really move; without it this is a DRY RUN that only lists what it would move
#   -Force        archive even though the task still has a row on TASK_BOARD.md (default: refuse)
#   -Root <dir>   manager folder (default: two levels above this script); mainly for tests
# Rules: same name already in the target = skip and report (never overwrite); nothing is ever deleted.
# Exit codes: 0 ok (also when nothing to move) | 1 error | 4 refused (bad task id, or task still on TASK_BOARD without -Force)
param([Parameter(Mandatory)][string]$Task, [switch]$Apply, [switch]$Force, [string]$Root = '')
$ErrorActionPreference = 'Stop'
trap { Write-Output ("error: " + $_.Exception.Message); exit 1 }

if ($Task -notmatch '^T-\d+[A-Za-z]?$') { Write-Output "refused: '$Task' is not a task id (T-<number>)"; exit 4 }
if (-not $Root) { $Root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent }
if (-not (Test-Path -LiteralPath $Root -PathType Container)) { Write-Output "error: root not found: $Root"; exit 1 }

# 1) refuse while the task is still on the board
$board = Join-Path $Root 'TASK_BOARD.md'
if ((Test-Path -LiteralPath $board) -and -not $Force) {
    $pat = '^\s*\|\s*' + [regex]::Escape($Task) + '\s*\|'
    $hit = @(Select-String -LiteralPath $board -Pattern $pat)
    if ($hit.Count -gt 0) {
        Write-Output "refused: $Task still has a row on TASK_BOARD.md (line $($hit[0].LineNumber)). Close/move it first, or use -Force."
        exit 4
    }
}

# 2) what to move: source dir, name test, target dir
$idEsc = [regex]::Escape($Task)
$plan = @(
    @{ Src = 'coordination\status';  Rx = ('^' + $idEsc + '(?![0-9A-Za-z])'); Dst = 'coordination\status_archive' },
    @{ Src = 'coordination\replies'; Rx = ('^' + $idEsc + '-');               Dst = 'coordination\replies_archive' },
    @{ Src = 'tmp';                  Rx = ('^primer-' + $idEsc + '-');        Dst = 'tmp\_archive' }
)

$moved = 0; $skipped = 0; $listed = 0
foreach ($p in $plan) {
    $srcDir = Join-Path $Root $p.Src
    if (-not (Test-Path -LiteralPath $srcDir -PathType Container)) { continue }
    $dstDir = Join-Path $Root $p.Dst
    foreach ($item in @(Get-ChildItem -LiteralPath $srcDir -Force | Where-Object { $_.Name -match $p.Rx })) {
        $target = Join-Path $dstDir $item.Name
        if (Test-Path -LiteralPath $target) {
            Write-Output ("SKIP (same name exists in target): {0} -> {1}" -f $item.FullName, $p.Dst)
            $skipped++
            continue
        }
        if (-not $Apply) {
            Write-Output ("WOULD MOVE: {0} -> {1}" -f $item.FullName, $p.Dst)
            $listed++
            continue
        }
        if (-not (Test-Path -LiteralPath $dstDir)) { New-Item -ItemType Directory -Path $dstDir -Force | Out-Null }
        Move-Item -LiteralPath $item.FullName -Destination $target
        Write-Output ("MOVED: {0} -> {1}" -f $item.FullName, $p.Dst)
        $moved++
    }
}

if ($Apply) { Write-Output ("done: moved={0} skipped={1}" -f $moved, $skipped) }
else { Write-Output ("dry run (nothing moved): would move={0} skipped={1}. Add -Apply to move." -f $listed, $skipped) }
exit 0
