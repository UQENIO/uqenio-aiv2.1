"""Reference UQENIO AI backend. Keep provider keys on the server only."""
from __future__ import annotations

import base64
import hashlib
import os
import secrets
import sqlite3
import uuid
from contextlib import contextmanager
from collections.abc import Iterator
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import httpx
from dotenv import load_dotenv
from fastapi import Depends, FastAPI, File, Header, HTTPException, UploadFile
from pydantic import BaseModel, Field

APP_DIR = Path(__file__).resolve().parent
load_dotenv(APP_DIR / ".env")
DB_PATH = Path(os.getenv("UQENIO_DB_PATH", str(APP_DIR / "uqenio.sqlite3")))
OPENAI_API_KEY = os.getenv("OPENAI_API_KEY", "").strip()
OPENAI_BASE_URL = os.getenv("OPENAI_BASE_URL", "https://api.openai.com/v1").rstrip("/")
OPENAI_MODEL = os.getenv("OPENAI_MODEL", "gpt-4.1-mini")
OPENAI_IMAGE_MODEL = os.getenv("OPENAI_IMAGE_MODEL", "gpt-image-1")
MAX_UPLOAD_BYTES = int(os.getenv("MAX_UPLOAD_BYTES", str(15 * 1024 * 1024)))

app = FastAPI(title="UQENIO AI API", version="2.1.0")


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


@contextmanager
def db() -> Iterator[sqlite3.Connection]:
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row
    try:
        yield conn
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def init_db() -> None:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    with db() as conn:
        conn.executescript("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS devices (
          install_id TEXT PRIMARY KEY, token_hash TEXT NOT NULL, created_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS conversations (
          id TEXT PRIMARY KEY, install_id TEXT NOT NULL, title TEXT NOT NULL,
          created_at TEXT NOT NULL, updated_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS messages (
          id TEXT PRIMARY KEY, conversation_id TEXT NOT NULL, role TEXT NOT NULL,
          content TEXT NOT NULL, created_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS assets (
          id TEXT PRIMARY KEY, install_id TEXT NOT NULL, kind TEXT NOT NULL,
          title TEXT NOT NULL, mime_type TEXT, url TEXT, content_base64 TEXT,
          text_content TEXT, created_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_conversations_owner ON conversations(install_id, updated_at);
        CREATE INDEX IF NOT EXISTS idx_messages_conversation ON messages(conversation_id, created_at);
        CREATE INDEX IF NOT EXISTS idx_assets_owner ON assets(install_id, created_at);
        """)


@app.on_event("startup")
def startup() -> None:
    init_db()


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def owner_from_header(authorization: str | None = Header(default=None)) -> str:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="Missing bearer token")
    token = authorization[7:].strip()
    if not token:
        raise HTTPException(status_code=401, detail="Missing bearer token")
    with db() as conn:
        row = conn.execute("SELECT install_id FROM devices WHERE token_hash=?", (token_hash(token),)).fetchone()
    if row is None:
        raise HTTPException(status_code=401, detail="Invalid or expired token")
    return str(row["install_id"])


class RegisterBody(BaseModel):
    install_id: str = Field(min_length=8, max_length=128)


class ConversationBody(BaseModel):
    title: str = Field(default="Nowa rozmowa", min_length=1, max_length=240)


class MessageBody(BaseModel):
    id: str | None = Field(default=None, max_length=128)
    role: str = Field(pattern="^(user|assistant)$")
    content: str = Field(min_length=1, max_length=100000)


class ChatBody(BaseModel):
    message: str = Field(min_length=1, max_length=50000)
    conversation_id: str | None = None
    history: list[dict[str, Any]] = Field(default_factory=list, max_length=100)


class ImageBody(BaseModel):
    prompt: str = Field(min_length=3, max_length=4000)
    size: str = Field(default="1024x1024", pattern="^(1024x1024|1536x1024|1024x1536)$")


class AssetBody(BaseModel):
    kind: str = Field(pattern="^(image|document)$")
    title: str = Field(min_length=1, max_length=500)
    mime_type: str | None = None
    text_content: str | None = None
    content_base64: str | None = None
    url: str | None = None


@app.get("/health")
def health() -> dict[str, Any]:
    return {"status": "ok", "ai_configured": bool(OPENAI_API_KEY), "version": "2.1.0"}


@app.post("/v1/register")
def register(body: RegisterBody) -> dict[str, str]:
    token = secrets.token_urlsafe(36)
    with db() as conn:
        conn.execute(
            "INSERT INTO devices(install_id, token_hash, created_at) VALUES(?,?,?) "
            "ON CONFLICT(install_id) DO UPDATE SET token_hash=excluded.token_hash, created_at=excluded.created_at",
            (body.install_id, token_hash(token), utc_now()),
        )
    return {"token": token}


@app.get("/v1/conversations")
def list_conversations(owner: str = Depends(owner_from_header)) -> dict[str, Any]:
    with db() as conn:
        rows = conn.execute(
            "SELECT id,title,created_at,updated_at FROM conversations WHERE install_id=? ORDER BY updated_at DESC",
            (owner,),
        ).fetchall()
    return {"items": [dict(row) for row in rows]}


@app.post("/v1/conversations")
def create_conversation(body: ConversationBody, owner: str = Depends(owner_from_header)) -> dict[str, str]:
    conversation_id = str(uuid.uuid4())
    now = utc_now()
    with db() as conn:
        conn.execute(
            "INSERT INTO conversations(id,install_id,title,created_at,updated_at) VALUES(?,?,?,?,?)",
            (conversation_id, owner, body.title.strip(), now, now),
        )
    return {"id": conversation_id, "title": body.title.strip(), "created_at": now, "updated_at": now}


def require_conversation(conn: sqlite3.Connection, conversation_id: str, owner: str) -> None:
    row = conn.execute("SELECT id FROM conversations WHERE id=? AND install_id=?", (conversation_id, owner)).fetchone()
    if row is None:
        raise HTTPException(status_code=404, detail="Conversation not found")


@app.get("/v1/conversations/{conversation_id}/messages")
def get_messages(conversation_id: str, owner: str = Depends(owner_from_header)) -> dict[str, Any]:
    with db() as conn:
        require_conversation(conn, conversation_id, owner)
        rows = conn.execute(
            "SELECT id,role,content,created_at FROM messages WHERE conversation_id=? ORDER BY created_at ASC",
            (conversation_id,),
        ).fetchall()
    return {"items": [dict(row) for row in rows]}


@app.post("/v1/conversations/{conversation_id}/messages")
def add_message(conversation_id: str, body: MessageBody, owner: str = Depends(owner_from_header)) -> dict[str, str]:
    message_id, now = body.id or str(uuid.uuid4()), utc_now()
    with db() as conn:
        require_conversation(conn, conversation_id, owner)
        conn.execute(
            "INSERT OR IGNORE INTO messages(id,conversation_id,role,content,created_at) VALUES(?,?,?,?,?)",
            (message_id, conversation_id, body.role, body.content, now),
        )
        conn.execute("UPDATE conversations SET updated_at=? WHERE id=?", (now, conversation_id))
    return {"id": message_id, "created_at": now}


@app.delete("/v1/conversations/{conversation_id}")
def delete_conversation(conversation_id: str, owner: str = Depends(owner_from_header)) -> dict[str, bool]:
    with db() as conn:
        require_conversation(conn, conversation_id, owner)
        conn.execute("DELETE FROM messages WHERE conversation_id=?", (conversation_id,))
        conn.execute("DELETE FROM conversations WHERE id=? AND install_id=?", (conversation_id, owner))
    return {"deleted": True}


async def openai_post(path: str, payload: dict[str, Any]) -> dict[str, Any]:
    if not OPENAI_API_KEY:
        raise HTTPException(status_code=503, detail="OPENAI_API_KEY is not configured")
    headers = {"Authorization": f"Bearer {OPENAI_API_KEY}", "Content-Type": "application/json"}
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(180.0, connect=20.0)) as client:
            response = await client.post(f"{OPENAI_BASE_URL}{path}", headers=headers, json=payload)
    except httpx.HTTPError as exc:
        raise HTTPException(status_code=502, detail="Unable to reach AI provider") from exc
    if response.is_error:
        try:
            detail = response.json().get("error", {}).get("message", "AI provider request failed")
        except Exception:
            detail = "AI provider request failed"
        raise HTTPException(status_code=502, detail=str(detail))
    try:
        return response.json()
    except ValueError as exc:
        raise HTTPException(status_code=502, detail="AI provider returned invalid JSON") from exc


@app.post("/v1/chat")
async def chat(body: ChatBody, owner: str = Depends(owner_from_header)) -> dict[str, str]:
    if body.conversation_id:
        with db() as conn:
            require_conversation(conn, body.conversation_id, owner)
    messages: list[dict[str, str]] = []
    for item in body.history[-80:]:
        role, content = item.get("role"), item.get("content")
        if role in ("user", "assistant") and isinstance(content, str) and content.strip():
            messages.append({"role": role, "content": content[:100000]})
    messages.append({"role": "user", "content": body.message})
    data = await openai_post("/chat/completions", {"model": OPENAI_MODEL, "messages": messages})
    try:
        answer = data["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError) as exc:
        raise HTTPException(status_code=502, detail="AI provider returned an unsupported chat response") from exc
    if not isinstance(answer, str) or not answer.strip():
        raise HTTPException(status_code=502, detail="AI provider returned an empty answer")
    return {"answer": answer}


@app.post("/v1/images/generate")
async def generate_image(body: ImageBody, owner: str = Depends(owner_from_header)) -> dict[str, str]:
    data = await openai_post("/images/generations", {
        "model": OPENAI_IMAGE_MODEL,
        "prompt": body.prompt,
        "size": body.size,
        "n": 1,
    })
    try:
        encoded = data["data"][0].get("b64_json")
        url = data["data"][0].get("url")
    except (KeyError, IndexError, TypeError) as exc:
        raise HTTPException(status_code=502, detail="AI provider returned an unsupported image response") from exc
    if encoded:
        return {"b64_json": encoded}
    if url:
        return {"url": url}
    raise HTTPException(status_code=502, detail="AI provider returned no image data")


@app.post("/v1/files/analyze")
async def analyze_file(file: UploadFile = File(...), owner: str = Depends(owner_from_header)) -> dict[str, str]:
    raw = await file.read(MAX_UPLOAD_BYTES + 1)
    if not raw:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(raw) > MAX_UPLOAD_BYTES:
        raise HTTPException(status_code=413, detail=f"File exceeds {MAX_UPLOAD_BYTES} bytes")
    name = (file.filename or "document").lower()
    mime = (file.content_type or "").lower()
    if name.endswith(".pdf") or mime == "application/pdf":
        try:
            from pypdf import PdfReader
            import io
            reader = PdfReader(io.BytesIO(raw))
            extracted = "\n\n".join((page.extract_text() or "") for page in reader.pages)
        except Exception as exc:
            raise HTTPException(status_code=400, detail="Unable to read PDF") from exc
        if not extracted.strip():
            raise HTTPException(status_code=422, detail="No selectable text found in PDF; scanned PDFs need OCR support")
        prompt = "Przeanalizuj poniższy dokument. Podsumuj najważniejsze informacje, daty, kwoty, obowiązki, ryzyka i niejasności. Nie wymyślaj brakujących danych.\n\n" + extracted[:100000]
        data = await openai_post("/chat/completions", {"model": OPENAI_MODEL, "messages": [{"role": "user", "content": prompt}]})
    elif mime in ("image/jpeg", "image/png") or name.endswith((".jpg", ".jpeg", ".png")):
        image_mime = "image/png" if mime == "image/png" or name.endswith(".png") else "image/jpeg"
        data_url = f"data:{image_mime};base64,{base64.b64encode(raw).decode('ascii')}"
        data = await openai_post("/chat/completions", {"model": OPENAI_MODEL, "messages": [{"role": "user", "content": [
            {"type": "text", "text": "Przeanalizuj załączony obraz lub dokument. Odczytaj widoczny tekst i opisz najważniejsze informacje. Nie zgaduj nieczytelnych fragmentów."},
            {"type": "image_url", "image_url": {"url": data_url}},
        ]}]})
    else:
        raise HTTPException(status_code=415, detail="Supported formats: PDF, PNG, JPG")
    try:
        result = data["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError) as exc:
        raise HTTPException(status_code=502, detail="AI provider returned an unsupported analysis response") from exc
    if not isinstance(result, str) or not result.strip():
        raise HTTPException(status_code=502, detail="AI provider returned an empty analysis")
    return {"text": result}


@app.get("/v1/assets")
def list_assets(owner: str = Depends(owner_from_header)) -> dict[str, Any]:
    with db() as conn:
        rows = conn.execute(
            "SELECT id,kind,title,mime_type,url,content_base64,text_content,created_at FROM assets WHERE install_id=? ORDER BY created_at DESC",
            (owner,),
        ).fetchall()
    return {"items": [dict(row) for row in rows]}


@app.post("/v1/assets")
def create_asset(body: AssetBody, owner: str = Depends(owner_from_header)) -> dict[str, str]:
    asset_id, now = str(uuid.uuid4()), utc_now()
    with db() as conn:
        conn.execute(
            "INSERT INTO assets(id,install_id,kind,title,mime_type,url,content_base64,text_content,created_at) VALUES(?,?,?,?,?,?,?,?,?)",
            (asset_id, owner, body.kind, body.title, body.mime_type, body.url, body.content_base64, body.text_content, now),
        )
    return {"id": asset_id, "created_at": now}


@app.delete("/v1/assets/{asset_id}")
def delete_asset(asset_id: str, owner: str = Depends(owner_from_header)) -> dict[str, bool]:
    with db() as conn:
        cursor = conn.execute("DELETE FROM assets WHERE id=? AND install_id=?", (asset_id, owner))
        deleted = cursor.rowcount
    if deleted == 0:
        raise HTTPException(status_code=404, detail="Asset not found")
    return {"deleted": True}
