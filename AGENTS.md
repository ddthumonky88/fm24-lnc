# Agent Guidelines & Rules

## Git Workflow
- **KHÔNG ĐƯỢC TỰ ĐỘNG COMMIT HOẶC PUSH CODE**:
  - Tuyệt đối không tự động chạy `git commit` hay `git push` sau khi sửa code.
  - Chỉ thực hiện `git commit` / `git push` khi người dùng (USER) có yêu cầu rõ ràng (ví dụ: "commit đi", "push code",...).

## FM24 LNC Auto-Sync
- Sau khi chỉnh sửa bất kỳ file nào trong `fm24-lnc-be/data/fm24_*.lnc`, luôn đảm bảo đồng bộ sang `D:\Games\Epic Games\FootballManager24\data\database\db\2430\lnc\all` bằng cách chạy:
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts\sync-fm24-lnc.ps1 -Once
  ```
  (hoặc kiểm tra watcher nền đã tự đồng bộ).

