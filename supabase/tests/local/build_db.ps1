$ErrorActionPreference = 'Continue'
$env:PATH = "C:\Program Files\PostgreSQL\16\bin;" + $env:PATH
$root = 'E:\mayur\New folder\student_pay'
$out = "$root\supabase\tests\local\build.log"
Remove-Item $out -ErrorAction SilentlyContinue
$splitter = "$root\supabase\tests\local\split_sql.py"

function Run-Sql($label, $file) {
  Add-Content $out ""
  Add-Content $out "===== $label : $file ====="
  # Split into single-line statements: this build's postgres --single
  # executes line-by-line (verified empirically).
  C:\Python313\python.exe $splitter $file 2>&1 |
    postgres --single -D E:\pgdata postgres 2>&1 |
    Out-File -Append -Encoding utf8 $out
}

Run-Sql 'SHIM' "$root\supabase\tests\local\000_shim_supabase.sql"
Get-ChildItem "$root\supabase\migrations\*.sql" | Sort-Object Name | ForEach-Object {
  Run-Sql 'MIGRATION' $_.FullName
}
# Supabase default table grants (emulated: authenticated/anon get table
# privileges; RLS policies then filter rows — same as cloud defaults).
"grant usage on schema public to authenticated, anon; grant select, insert, update, delete on all tables in schema public to authenticated; grant select on all tables in schema public to anon; grant usage, select on all sequences in schema public to authenticated, anon;" |
  postgres --single -D E:\pgdata postgres 2>&1 |
  Out-File -Append -Encoding utf8 $out

Write-Output 'build-done'
