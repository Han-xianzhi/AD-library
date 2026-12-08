[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Set-Location -Path $PSScriptRoot

Write-Host "=== 1. 拉取云端最新库 ===" -ForegroundColor Cyan
git pull --no-rebase origin main
if ($LASTEXITCODE -ne 0) {
    Write-Host "拉取失败或存在冲突！请先手动处理（建议备份当前修改后重新拉取）。" -ForegroundColor Red
    pause
    exit 1
}

$status = git status --porcelain
if ([string]::IsNullOrWhiteSpace($status)) {
    Write-Host "本地没有新修改，已是最新状态。" -ForegroundColor Green
    pause
    exit 0
}

Write-Host "=== 2. 提交本地修改 ===" -ForegroundColor Cyan
$msg = Read-Host "请输入更新说明（直接回车使用默认时间说明）"
if ([string]::IsNullOrWhiteSpace($msg)) {
    $msg = "chore: 同步库文件 $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
}

git add .
git commit -m $msg
if ($LASTEXITCODE -ne 0) {
    Write-Host "提交失败，请检查上方提示。" -ForegroundColor Red
    pause
    exit 1
}

Write-Host "=== 3. 推送到 GitHub ===" -ForegroundColor Cyan
git push origin main
if ($LASTEXITCODE -ne 0) {
    Write-Host "推送失败，请检查网络或 GitHub 登录状态。" -ForegroundColor Red
    pause
    exit 1
}

Write-Host "同步完成！" -ForegroundColor Green
pause
