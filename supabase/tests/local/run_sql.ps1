param([Parameter(Mandatory = $true)][string]$File)
$ErrorActionPreference = 'Continue'
$env:PATH = "C:\Program Files\PostgreSQL\16\bin;" + $env:PATH
$root = 'E:\mayur\New folder\student_pay'
C:\Python313\python.exe "$root\supabase\tests\local\split_sql.py" $File 2>&1 |
  postgres --single -D E:\pgdata postgres 2>&1
