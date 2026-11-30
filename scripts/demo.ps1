$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

# moon run propagates the program's SAT=10 / UNSAT=20 exit code.
# PS7.3+ sets $LASTEXITCODE for native commands; the adapter below also works on Windows PowerShell.
function Invoke-Quiescent {
  param([Parameter(ValueFromRemainingArguments = $true)][string[]]$CliArgs)
  if ($PSVersionTable.PSVersion -ge [version]'7.3') {
    & moon run --target native cmd/main -- @CliArgs
    return
  }
  $output = & moon run --target native cmd/main -- @CliArgs
  $code = $LASTEXITCODE
  $output | ForEach-Object { Write-Output $_ }
  $global:LASTEXITCODE = $code
}

Write-Output '=== build ==='
& moon build --target native
if ($LASTEXITCODE -ne 0) { throw "moon build failed: $LASTEXITCODE" }

Write-Output '=== help ==='
Invoke-Quiescent --help

Write-Output '=== SAT (expected exit 10) ==='
Invoke-Quiescent solve --proof examples/formula_sat.cnf
if ($LASTEXITCODE -ne 10) { throw "expected SAT exit 10, got $LASTEXITCODE" }

Write-Output '=== UNSAT (expected exit 20) ==='
Invoke-Quiescent solve --proof examples/formula.cnf
if ($LASTEXITCODE -ne 20) { throw "expected UNSAT exit 20, got $LASTEXITCODE" }

Write-Output '=== UNKNOWN (expected exit 1) ==='
Invoke-Quiescent solve --budget 0 examples/formula.cnf
if ($LASTEXITCODE -ne 1) { throw "expected UNKNOWN exit 1, got $LASTEXITCODE" }

Write-Output '=== solved sudoku ==='
Invoke-Quiescent sudoku examples/solved.sudoku
if ($LASTEXITCODE -ne 10) { throw "expected sudoku SAT exit 10, got $LASTEXITCODE" }

Write-Output '=== unsat sudoku (expected exit 20) ==='
Invoke-Quiescent sudoku examples/unsat.sudoku
if ($LASTEXITCODE -ne 20) { throw "expected sudoku UNSAT exit 20, got $LASTEXITCODE" }

Write-Output '=== 8 queens ==='
$Queens = (Get-Content examples/queens.txt -Raw).Trim()
Invoke-Quiescent queens $Queens
if ($LASTEXITCODE -ne 10) { throw "expected queens SAT exit 10, got $LASTEXITCODE" }

Write-Output '=== encode sudoku ==='
$SudokuCnf = Invoke-Quiescent encode sudoku examples/solved.sudoku
if ($LASTEXITCODE -ne 0) { throw "expected encode exit 0, got $LASTEXITCODE" }
$SudokuCnf | Select-Object -First 3

Write-Output '=== encode queens ==='
Invoke-Quiescent encode queens 4

Write-Output '=== stdin ==='
Get-Content examples/formula_sat.cnf -Raw | Invoke-Quiescent solve --quiet -
if ($LASTEXITCODE -ne 10) { throw "expected stdin SAT exit 10, got $LASTEXITCODE" }

Write-Output '=== malformed input (expected exit 2) ==='
$previous = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
Invoke-Quiescent solve examples/unsat.sudoku
if ($LASTEXITCODE -ne 2) { throw "expected parse error exit 2, got $LASTEXITCODE" }
$ErrorActionPreference = $previous

Write-Output 'Demo completed successfully.'
