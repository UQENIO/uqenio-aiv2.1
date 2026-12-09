"""Reference UQENIO AI backend. Keep provider keys on the server only."""
from __future__ import annotations

import base64
import hashlib
import json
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
OPENAI_IMAGE_MODEL = os.getenv("IMAGE_MODEL", os.getenv("OPENAI_IMAGE_MODEL", "gpt-image-1"))
IMAGE_API_KEY = os.getenv("IMAGE_API_KEY", OPENAI_API_KEY).strip()
IMAGE_BASE_URL = os.getenv("IMAGE_BASE_URL", OPENAI_BASE_URL).rstrip("/")
GOOGLE_CLIENT_ID = os.getenv("GOOGLE_CLIENT_ID", "").strip()
TAVILY_API_KEY = os.getenv("TAVILY_API_KEY", "").strip()
ANDROID_PACKAGE_NAME = os.getenv("ANDROID_PACKAGE_NAME", "com.uqenio.ai")
GOOGLE_PLAY_SERVICE_ACCOUNT = os.getenv("GOOGLE_PLAY_SERVICE_ACCOUNT_JSON", "").strip()
MODEL_CATALOG = json.loads(os.getenv("UQENIO_MODELS_JSON", json.dumps({
    "default": {"label": "Model domyślny", "model": OPENAI_MODEL}
})))
PLAN_LIMITS = {
    "free": {"queries": 10, "images": 3},
    "plus": {"queries": 30, "images": 10},
    "pro": {"queries": None, "images": 30},
    "ultra": {"queries": None, "images": None},
}
PLAY_PRODUCTS = {
    "uqenio_plus_monthly": "plus",
    "uqenio_pro_monthly": "pro",
    "uqenio_ultra_monthly": "ultra",
}
MAX_UPLOAD_BYTES = int(os.getenv("MAX_UPLOAD_BYTES", str(15 * 1024 * 1024)))

app = FastAPI(title="UQENIO AI API", version="2.2.0")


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
        CREATE TABLE IF NOT EXISTS users (
          user_id TEXT PRIMARY KEY, email TEXT NOT NULL, display_name TEXT NOT NULL,
          picture TEXT, plan TEXT NOT NULL DEFAULT 'free', created_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS usage_daily (
          owner_id TEXT NOT NULL, day TEXT NOT NULL, queries INTEGER NOT NULL DEFAULT 0,
          images INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(owner_id, day)
        );
        CREATE TABLE IF NOT EXISTS purchases (
          purchase_token_hash TEXT PRIMARY KEY, owner_id TEXT NOT NULL, product_id TEXT NOT NULL,
          plan TEXT NOT NULL, expiry_time TEXT, updated_at TEXT NOT NULL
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



class GoogleAuthBody(BaseModel):
    id_token: str = Field(min_length=30, max_length=10000)


class ChatBody(BaseModel):
    message: str = Field(min_length=1, max_length=50000)
    conversation_id: str | None = None
    history: list[dict[str, Any]] = Field(default_factory=list, max_length=100)
    model: str = Field(default="auto", max_length=80)
    web_search: bool = False


class PurchaseBody(BaseModel):
    product_id: str
    purchase_token: str = Field(min_length=20, max_length=10000)


def issue_session(owner_id: str) -> str:
    token = secrets.token_urlsafe(48)
    with db() as conn:
        conn.execute(
            "INSERT INTO devices(install_id, token_hash, created_at) VALUES(?,?,?) "
            "ON CONFLICT(install_id) DO UPDATE SET token_hash=excluded.token_hash, created_at=excluded.created_at",
            (owner_id, token_hash(token), utc_now()),
        )
    return token


def get_user(owner_id: str) -> dict[str, Any]:
    with db() as conn:
        row = conn.execute(
            "SELECT user_id,email,display_name,picture,plan FROM users WHERE user_id=?", (owner_id,)
        ).fetchone()
        if not row:
            raise HTTPException(status_code=401, detail="Account not found")
        if row["plan"] != "free":
            purchase = conn.execute(
                "SELECT expiry_time FROM purchases WHERE owner_id=? ORDER BY updated_at DESC LIMIT 1",
                (owner_id,),
            ).fetchone()
            expiry = purchase["expiry_time"] if purchase else None
            if expiry:
                try:
                    if datetime.fromisoformat(expiry.replace("Z", "+00:00")) <= datetime.now(timezone.utc):
                        conn.execute("UPDATE users SET plan='free' WHERE user_id=?", (owner_id,))
                        row = conn.execute(
                            "SELECT user_id,email,display_name,picture,plan FROM users WHERE user_id=?", (owner_id,)
                        ).fetchone()
                except ValueError:
                    pass
    return dict(row)


def daily_usage(owner_id: str) -> dict[str, int]:
    day = datetime.now(timezone.utc).date().isoformat()
    with db() as conn:
        row = conn.execute(
            "SELECT queries,images FROM usage_daily WHERE owner_id=? AND day=?", (owner_id, day)
        ).fetchone()
    return {"queries": int(row["queries"]) if row else 0, "images": int(row["images"]) if row else 0}


def consume_usage(owner_id: str, kind: str) -> None:
    user = get_user(owner_id)
    limits = PLAN_LIMITS.get(user["plan"], PLAN_LIMITS["free"])
    field = "queries" if kind == "query" else "images"
    limit = limits[field]
    usage = daily_usage(owner_id)
    if limit is not None and usage[field] >= limit:
        raise HTTPException(status_code=429, detail=f"Dzienny limit planu {user['plan'].upper()} został wykorzystany.")
    day = datetime.now(timezone.utc).date().isoformat()
    with db() as conn:
        conn.execute(
            "INSERT INTO usage_daily(owner_id,day,queries,images) VALUES(?,?,?,?) "
            "ON CONFLICT(owner_id,day) DO UPDATE SET " + field + "=" + field + "+1",
            (owner_id, day, 1 if kind == "query" else 0, 1 if kind == "image" else 0),
        )


async def search_web(query: str) -> list[dict[str, str]]:
    if not TAVILY_API_KEY:
        raise HTTPException(status_code=503, detail="Wyszukiwanie internetu nie jest skonfigurowane (TAVILY_API_KEY).")
    try:
        async with httpx.AsyncClient(timeout=25) as client:
            response = await client.post(
                "https://api.tavily.com/search",
                json={"api_key": TAVILY_API_KEY, "query": query, "search_depth": "basic",
                      "max_results": 5, "include_answer": False},
            )
            response.raise_for_status()
            payload = response.json()
        return [
            {"title": str(item.get("title", "")), "url": str(item.get("url", "")),
             "content": str(item.get("content", ""))[:1800]}
            for item in payload.get("results", []) if item.get("url")
        ]
    except httpx.HTTPError as exc:
        raise HTTPException(status_code=502, detail="Nie udało się wykonać wyszukiwania internetowego.") from exc


@app.post("/v1/auth/google")
def google_auth(body: GoogleAuthBody) -> dict[str, Any]:
    if not GOOGLE_CLIENT_ID:
        raise HTTPException(status_code=503, detail="Logowanie Google nie jest skonfigurowane na serwerze.")
    try:
        from google.oauth2 import id_token
        from google.auth.transport import requests as google_requests
        claims = id_token.verify_oauth2_token(body.id_token, google_requests.Request(), GOOGLE_CLIENT_ID)
    except Exception as exc:
        raise HTTPException(status_code=401, detail="Nie udało się zweryfikować konta Google.") from exc
    if not claims.get("email_verified"):
        raise HTTPException(status_code=403, detail="Konto Google nie ma zweryfikowanego adresu e-mail.")
    owner_id = "google:" + str(claims["sub"])
    with db() as conn:
        conn.execute(
            "INSERT INTO users(user_id,email,display_name,picture,plan,created_at) VALUES(?,?,?,?,?,?) "
            "ON CONFLICT(user_id) DO UPDATE SET email=excluded.email,display_name=excluded.display_name,picture=excluded.picture",
            (owner_id, claims.get("email", ""), claims.get("name", "Użytkownik"),
             claims.get("picture"), "free", utc_now()),
        )
    return {"token": issue_session(owner_id), "user": get_user(owner_id)}


@app.get("/v1/me")
def me(owner: str = Depends(owner_from_header)) -> dict[str, Any]:
    user = get_user(owner)
    limits = PLAN_LIMITS.get(user["plan"], PLAN_LIMITS["free"])
    return {"user": user, "usage": daily_usage(owner), "limits": limits}


@app.get("/v1/models")
def models(owner: str = Depends(owner_from_header)) -> dict[str, Any]:
    return {"models": [{"id": key, "label": value.get("label", key)} for key, value in MODEL_CATALOG.items()],
            "auto": True}


@app.post("/v1/billing/verify")
def verify_purchase(body: PurchaseBody, owner: str = Depends(owner_from_header)) -> dict[str, Any]:
    plan = PLAY_PRODUCTS.get(body.product_id)
    if not plan:
        raise HTTPException(status_code=400, detail="Nieznany produkt Google Play.")
    if not GOOGLE_PLAY_SERVICE_ACCOUNT:
        raise HTTPException(status_code=503, detail="Weryfikacja Google Play nie jest skonfigurowana na serwerze.")
    try:
        from google.oauth2 import service_account
        from googleapiclient.discovery import build
        credentials_info = json.loads(GOOGLE_PLAY_SERVICE_ACCOUNT)
        credentials = service_account.Credentials.from_service_account_info(
            credentials_info, scopes=["https://www.googleapis.com/auth/androidpublisher"])
        publisher = build("androidpublisher", "v3", credentials=credentials, cache_discovery=False)
        result = publisher.purchases().subscriptionsv2().get(
            packageName=ANDROID_PACKAGE_NAME, token=body.purchase_token
        ).execute()
        state = result.get("subscriptionState", "")
        items = result.get("lineItems", [])
        matched = any(item.get("productId") == body.product_id for item in items)
        if state not in ("SUBSCRIPTION_STATE_ACTIVE", "SUBSCRIPTION_STATE_IN_GRACE_PERIOD") or not matched:
            raise HTTPException(status_code=402, detail="Subskrypcja nie jest aktywna lub produkt nie pasuje.")
        expiry = next((item.get("expiryTime") for item in items if item.get("productId") == body.product_id), None)
    except HTTPException:
        raise
    except Exception as exc:
        raise HTTPException(status_code=502, detail="Nie udało się zweryfikować zakupu w Google Play.") from exc
    with db() as conn:
        purchase_hash = token_hash(body.purchase_token)
        existing = conn.execute(
            "SELECT owner_id FROM purchases WHERE purchase_token_hash=?",
            (purchase_hash,),
        ).fetchone()
        if existing and existing["owner_id"] != owner:
            raise HTTPException(status_code=409, detail="Ten zakup jest już przypisany do innego konta.")
        conn.execute(
            "INSERT INTO purchases(purchase_token_hash,owner_id,product_id,plan,expiry_time,updated_at) VALUES(?,?,?,?,?,?) "
            "ON CONFLICT(purchase_token_hash) DO UPDATE SET product_id=excluded.product_id,plan=excluded.plan,expiry_time=excluded.expiry_time,updated_at=excluded.updated_at",
            (purchase_hash, owner, body.product_id, plan, expiry, utc_now()),
        )
        conn.execute("UPDATE users SET plan=? WHERE user_id=?", (plan, owner))
    return me(owner)


@app.get("/health")
def health() -> dict[str, Any]:
    return {
        "status": "ok",
        "ai_configured": bool(OPENAI_API_KEY),
        "image_configured": bool(IMAGE_API_KEY),
        "web_search_configured": bool(TAVILY_API_KEY),
        "google_auth_configured": bool(GOOGLE_CLIENT_ID),
        "billing_configured": bool(GOOGLE_PLAY_SERVICE_ACCOUNT),
        "version": "2.2.0",
    }


@app.post("/v1/register")
def register(body: RegisterBody) -> dict[str, str]:
    if body.install_id.startswith("google:"):
        raise HTTPException(status_code=403, detail="Google account sessions must be created through Google sign-in.")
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
async def chat(body: ChatBody, owner: str = Depends(owner_from_header)) -> dict[str, Any]:
    if body.conversation_id:
        with db() as conn:
            require_conversation(conn, body.conversation_id, owner)
    consume_usage(owner, "query")
    model_id = body.model
    if model_id == "auto":
        preferred = "reasoning" if len(body.message) > 700 or any(
            term in body.message.lower() for term in ("porównaj", "przeanalizuj", "oblicz", "wyjaśnij dokładnie")
        ) else "fast"
        model_id = preferred if preferred in MODEL_CATALOG else next(iter(MODEL_CATALOG), "default")
    model_config = MODEL_CATALOG.get(model_id)
    if not model_config:
        raise HTTPException(status_code=400, detail="Wybrany model AI nie jest dostępny.")
    model_name = model_config.get("model")
    if not model_name:
        raise HTTPException(status_code=503, detail="Model nie ma skonfigurowanego identyfikatora dostawcy.")
    auto_search = any(
        term in body.message.lower()
        for term in ("dzisiaj", "aktualnie", "najnowsze", "teraz", "w tym tygodniu", "sprawdź w internecie")
    )
    use_search = body.web_search or (auto_search and bool(TAVILY_API_KEY))
    sources = await search_web(body.message) if use_search else []
    messages: list[dict[str, str]] = []
    for item in body.history[-80:]:
        role, content = item.get("role"), item.get("content")
        if role in ("user", "assistant") and isinstance(content, str) and content.strip():
            messages.append({"role": role, "content": content[:100000]})
    prompt = body.message
    if sources:
        context = "\\n\\n".join(
            f"[{i+1}] {source['title']}\\nURL: {source['url']}\\n{source['content']}"
            for i, source in enumerate(sources)
        )
        prompt = ("Odpowiedz po polsku, wykorzystując poniższe wyniki wyszukiwania. "
                  "Oddziel fakty od niepewności i dodaj na końcu sekcję Źródła z linkami.\\n\\n"
                  f"WYNIKI:\\n{context}\\n\\nPYTANIE:\\n{body.message}")
    messages.append({"role": "user", "content": prompt})
    data = await openai_post("/chat/completions", {"model": model_name, "messages": messages})
    try:
        answer = data["choices"][0]["message"]["content"]
    except (KeyError, IndexError, TypeError) as exc:
        raise HTTPException(status_code=502, detail="AI provider returned an unsupported chat response") from exc
    if not isinstance(answer, str) or not answer.strip():
        raise HTTPException(status_code=502, detail="AI provider returned an empty chat response")
    if sources:
        links = "\\n\\nŹródła:\\n" + "\\n".join(
            f"- [{source['title'] or source['url']}]({source['url']})" for source in sources
        )
        answer = answer.rstrip() + links
    return {"answer": answer, "model": model_id, "web_used": bool(sources), "sources": sources}


async def image_provider_post(payload: dict[str, Any]) -> dict[str, Any]:
    if not IMAGE_API_KEY:
        raise HTTPException(status_code=503, detail="Generowanie obrazów wymaga osobnego IMAGE_API_KEY dostawcy obrazów.")
    try:
        async with httpx.AsyncClient(timeout=httpx.Timeout(240.0, connect=25.0)) as client:
            response = await client.post(
                f"{IMAGE_BASE_URL}/images/generations",
                headers={"Authorization": f"Bearer {IMAGE_API_KEY}", "Content-Type": "application/json"},
                json=payload,
            )
    except httpx.HTTPError as exc:
        raise HTTPException(status_code=502, detail="Nie można połączyć się z dostawcą obrazów.") from exc
    if response.is_error:
        raise HTTPException(status_code=502, detail="Dostawca obrazów odrzucił żądanie. Sprawdź IMAGE_BASE_URL, IMAGE_MODEL i klucz.")
    try:
        return response.json()
    except ValueError as exc:
        raise HTTPException(status_code=502, detail="Dostawca obrazów zwrócił nieprawidłową odpowiedź.") from exc


@app.post("/v1/images/generate")
async def generate_image(body: ImageBody, owner: str = Depends(owner_from_header)) -> dict[str, str]:
    consume_usage(owner, "image")
    data = await image_provider_post({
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
        user = get_user(owner)
        if user["plan"] not in ("pro", "ultra"):
            raise HTTPException(status_code=403, detail="Analiza PDF jest dostępna w planach PRO i ULTRA.")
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
