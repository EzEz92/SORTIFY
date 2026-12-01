# CLAUDE.md

## 語言

- **所有回答一律使用繁體中文**（包含說明、計畫、摘要與程式碼註解）。
- 程式碼識別字、指令、檔案路徑、錯誤訊息原文維持英文。
- Git commit 訊息使用繁體中文。

## 專案概述

Sortify AI Assistant：智能文件分析與問答系統。

| 部分 | 技術 | 位置 |
| --- | --- | --- |
| 前端 | React 18 + TypeScript + Ant Design + TailwindCSS（Create React App） | `frontend/` |
| 後端 | FastAPI + uv（Python ≥ 3.11） | `backend/` |
| 資料庫 | MongoDB（motor）+ ChromaDB（向量） | — |
| AI | Google Gemini、sentence-transformers、PyTorch（CUDA 12.4） | — |
| 評估 | QA / 檢索評估腳本 | `evaluation/` |
| 安裝程式 | Inno Setup + PowerShell | `installer/` |

## 常用指令

```bash
# 後端（在 backend/ 執行）
uv sync
uv run uvicorn app.main:app --reload        # http://localhost:8000
uv run pytest tests/ -v
uv run pytest tests/unit -v                 # 單元測試（mock，不需資料庫）
uv run pytest -m integration                # 整合測試（需要 MongoDB）

# 前端（在 frontend/ 執行）
npm install
npm start                                   # http://localhost:3000，/api/* 經 setupProxy.js 代理到 8000
npm run build

# Windows 安裝程式
powershell -ExecutionPolicy Bypass -File installer\build.ps1
```

設定檔：`backend/.env`（範本 `backend/example.env`）、`frontend/.env`（範本 `frontend/.env.example`）。不要提交 `.env`。

## 後端架構

- `app/main.py`：FastAPI 進入點，路由統一在 `ROUTERS_CONFIG` 註冊；設定 `FRONTEND_DIST` 時會同時提供前端靜態頁面（安裝版使用）。
- `app/apis/v1/`：API 路由（前綴 `/api/v1`）。
- `app/core/`：設定（`config.py`，pydantic-settings 讀取 `.env`）、安全、例外、日誌、中介軟體、擁有權檢查。
- `app/crud/`：MongoDB 資料存取。
- `app/models/`：Pydantic 模型。
- `app/services/`：業務邏輯
  - `ai/`：統一 AI 服務、Prompt 管理、快取
  - `intent_handlers/`：依問題意圖（`QuestionIntent`）分派的處理器
  - `qa_orchestrator.py`、`qa_core/`、`qa_workflow/`：智能問答流程
  - `vector/`：Embedding、ChromaDB、混合檢索（RRF）
  - `document/`：文件處理、向量化佇列、實體擷取
- `app/utils/`：集中化的共用工具（文本處理、檔案處理等）——新增輔助函數前先檢查這裡，避免重複實作。

## 開發慣例

- 每個使用者只能存取自己的文件與對話：涉及資源存取時使用 `core/ownership_checker.py` / `core/resource_helpers.py`。
- 新增 API 路由時，加到 `main.py` 的 `ROUTERS_CONFIG`。
- 新增設定值時，同步更新 `core/config.py` 與 `example.env`。
- 前端 API 呼叫透過 `frontend/src/services/` 中的 service 與 `apiClient.ts`，使用相對路徑 `/api/v1`。
- 依賴管理使用 uv（`uv add` / `uv remove`），保持 `uv.lock` 同步；PyTorch 從 `pytorch-gpu`（cu124）索引安裝。
- 修改後端程式碼後執行相關測試；單元測試放 `tests/unit/`，整合測試放 `tests/integration/`。
