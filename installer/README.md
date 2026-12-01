# Sortify Windows 安裝程式

把 Sortify（前端 + 後端 + MongoDB）打包成單一 `SortifySetup-x.y.z.exe`，使用者不需要自行安裝 Python、Node.js 或 MongoDB。

## 建置安裝程式（開發者）

需求：

- Node.js / npm（建置前端）
- [Inno Setup 6.3+](https://jrsoftware.org/isinfo.php)：`winget install JRSoftware.InnoSetup`
- 網路連線（下載 uv 與 MongoDB，會快取於 `installer/build/cache`）

```powershell
powershell -ExecutionPolicy Bypass -File installer\build.ps1
# 可選參數
#   -Version 0.2.0                 安裝程式版本號
#   -GoogleClientId xxx.apps...    啟用 Google 登入（建置時寫入前端）
#   -SkipFrontend                  沿用現有 frontend\build
#   -MongoVersion 7.0.14 -UvVersion 0.9.5
```

產出：`installer/output/SortifySetup-<版本>.exe`

## 安裝程式做了什麼

| 階段 | 內容 |
| --- | --- |
| 建置時 | 建置前端靜態檔、下載 `uv.exe` 與 `mongod.exe`、複製後端原始碼（不含 tests/docs） |
| 安裝時 | 詢問 Gemini API Key → 產生 `backend\.env`（隨機 `SECRET_KEY`）→ `uv sync` 安裝 Python 3.12 與依賴（含 PyTorch CUDA 版，約 3~5 GB）→ 預先下載 Embedding 模型 |
| 執行時 | 啟動內附 MongoDB（`127.0.0.1:27027`）與後端（`localhost:8000`），後端同時提供前端頁面，自動開啟瀏覽器 |

### 目錄

- 程式：`%LOCALAPPDATA%\Programs\Sortify`（不需系統管理員權限）
- 資料：`%LOCALAPPDATA%\Sortify`
  - `mongodb\` 資料庫、`chromadb\` 向量索引、`uploads\` 上傳檔案
  - `logs\` 記錄檔（`install.log`、`backend.log`、`backend-error.log`、`mongod.log`）
- 設定：`%LOCALAPPDATA%\Programs\Sortify\backend\.env`（修改後重新啟動 Sortify 生效）

### 開始功能表

- **Sortify**：啟動並開啟瀏覽器（已在執行時直接開啟瀏覽器）
- **停止 Sortify**：關閉後端與 MongoDB
- **Sortify 修復安裝**：重新執行依賴安裝（安裝時網路中斷可用此修復）
- **Sortify 資料與記錄檔**

解除安裝時會詢問是否一併刪除使用者資料（預設保留）。升級安裝會保留 `.env` 與所有資料。

## 注意事項

- Redis 在安裝版中預設停用（`REDIS_ENABLED=False`）。
- Gmail 整合需在 Google Cloud Console 將重新導向 URI 設為 `http://localhost:8000/auth/gmail-callback`。
- 後端只有在設定環境變數 `FRONTEND_DIST` 時才會提供前端頁面，開發模式（`npm start` + `uvicorn --reload`）不受影響。
