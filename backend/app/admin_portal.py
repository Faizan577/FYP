from __future__ import annotations

import csv
import base64
import binascii
import hashlib
import hmac
import io
import json
import os
import secrets
import sqlite3
import time
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Annotated, Any, Iterator, Literal

from fastapi import APIRouter, Depends, Header, HTTPException, Request, Response
from fastapi.responses import FileResponse, HTMLResponse, StreamingResponse
from pydantic import BaseModel, ConfigDict, Field


BACKEND_DIR = Path(__file__).resolve().parents[1]
REPOSITORY_DIR = BACKEND_DIR.parent
DATABASE_PATH = Path(
    os.getenv("ADMIN_DATABASE_PATH", BACKEND_DIR / "data" / "admin.sqlite3")
)
COOKIE_NAME = "baghbani_admin_session"
SESSION_HOURS = 8
PASSWORD_ITERATIONS = 310_000
SAMPLE_LISTING_IDS = {*(f"market_{n}" for n in range(1, 10)), "land_1", "land_2"}
router = APIRouter()
_login_failures: dict[str, tuple[int, float]] = {}


@contextmanager
def _connect() -> Iterator[sqlite3.Connection]:
    DATABASE_PATH.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(DATABASE_PATH, timeout=10)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA foreign_keys = ON")
    try:
        yield connection
        connection.commit()
    except Exception:
        connection.rollback()
        raise
    finally:
        connection.close()


def initialize_admin_database() -> None:
    with _connect() as db:
        db.executescript(
            """
            CREATE TABLE IF NOT EXISTS admin_users (
                email TEXT PRIMARY KEY COLLATE NOCASE,
                password_hash TEXT NOT NULL,
                password_salt TEXT NOT NULL,
                role TEXT NOT NULL CHECK (role IN ('admin', 'superadmin')),
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS users (
                id TEXT PRIMARY KEY,
                email TEXT NOT NULL UNIQUE COLLATE NOCASE,
                name TEXT NOT NULL,
                role TEXT NOT NULL DEFAULT 'user',
                phone TEXT NOT NULL DEFAULT '',
                whatsapp_number TEXT NOT NULL DEFAULT '',
                address TEXT NOT NULL DEFAULT '',
                location TEXT NOT NULL DEFAULT '',
                registered_at TEXT NOT NULL,
                password_hash TEXT NOT NULL,
                password_salt TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'active'
                    CHECK (status IN ('active', 'suspended')),
                deleted_at TEXT
            );
            CREATE TABLE IF NOT EXISTS sessions (
                token_hash TEXT PRIMARY KEY,
                subject TEXT NOT NULL,
                kind TEXT NOT NULL CHECK (kind IN ('admin', 'user')),
                expires_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS listings (
                id TEXT PRIMARY KEY,
                owner_id TEXT NOT NULL REFERENCES users(id),
                title TEXT NOT NULL,
                description TEXT NOT NULL DEFAULT '',
                images_json TEXT NOT NULL DEFAULT '[]',
                location TEXT NOT NULL DEFAULT '',
                acreage TEXT NOT NULL DEFAULT '',
                soil_type TEXT NOT NULL DEFAULT '',
                water_source TEXT NOT NULL DEFAULT '',
                preferred_crop TEXT NOT NULL DEFAULT '',
                listing_status TEXT NOT NULL DEFAULT 'Available',
                created_at TEXT NOT NULL,
                hidden INTEGER NOT NULL DEFAULT 0 CHECK (hidden IN (0, 1)),
                moderation_note TEXT NOT NULL DEFAULT ''
            );
            CREATE TABLE IF NOT EXISTS farmer_profiles (
                farmer_id TEXT PRIMARY KEY,
                owner_id TEXT NOT NULL REFERENCES users(id),
                name TEXT NOT NULL DEFAULT '',
                skills_json TEXT NOT NULL DEFAULT '[]',
                services_json TEXT NOT NULL DEFAULT '[]',
                experience_years INTEGER NOT NULL DEFAULT 0,
                location TEXT NOT NULL DEFAULT '',
                availability INTEGER NOT NULL DEFAULT 1,
                description TEXT NOT NULL DEFAULT '',
                profile_image TEXT NOT NULL DEFAULT '',
                phone TEXT NOT NULL DEFAULT '',
                whatsapp TEXT NOT NULL DEFAULT '',
                address TEXT NOT NULL DEFAULT '',
                synced_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS nurseries (
                id TEXT PRIMARY KEY,
                owner_id TEXT NOT NULL REFERENCES users(id),
                nursery_name TEXT NOT NULL,
                owner_name TEXT NOT NULL DEFAULT '',
                phone TEXT NOT NULL DEFAULT '',
                address TEXT NOT NULL DEFAULT '',
                city TEXT NOT NULL DEFAULT '',
                latitude REAL NOT NULL DEFAULT 0,
                longitude REAL NOT NULL DEFAULT 0,
                description TEXT NOT NULL DEFAULT '',
                opening_hours TEXT NOT NULL DEFAULT '',
                image TEXT NOT NULL DEFAULT '',
                approval_status TEXT NOT NULL DEFAULT 'Pending'
                    CHECK (approval_status IN ('Pending', 'Approved', 'Rejected')),
                moderation_note TEXT NOT NULL DEFAULT '',
                rating REAL NOT NULL DEFAULT 0,
                reviews_count INTEGER NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                synced_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS nursery_plants (
                id TEXT PRIMARY KEY,
                nursery_id TEXT NOT NULL REFERENCES nurseries(id),
                owner_id TEXT NOT NULL REFERENCES users(id),
                nursery_name TEXT NOT NULL,
                name TEXT NOT NULL,
                scientific_name TEXT NOT NULL DEFAULT '',
                category TEXT NOT NULL DEFAULT '',
                price REAL NOT NULL DEFAULT 0,
                quantity INTEGER NOT NULL DEFAULT 0,
                height TEXT NOT NULL DEFAULT '',
                description TEXT NOT NULL DEFAULT '',
                images_json TEXT NOT NULL DEFAULT '[]',
                availability INTEGER NOT NULL DEFAULT 1 CHECK (availability IN (0, 1)),
                removed_at TEXT,
                moderation_note TEXT NOT NULL DEFAULT '',
                rating REAL NOT NULL DEFAULT 0,
                created_at TEXT NOT NULL,
                synced_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS plant_orders (
                id TEXT PRIMARY KEY,
                buyer_id TEXT NOT NULL REFERENCES users(id),
                buyer_name TEXT NOT NULL,
                buyer_phone TEXT NOT NULL DEFAULT '',
                nursery_id TEXT NOT NULL,
                nursery_name TEXT NOT NULL,
                plant_id TEXT NOT NULL,
                plant_name TEXT NOT NULL,
                plant_image TEXT NOT NULL DEFAULT '',
                quantity INTEGER NOT NULL DEFAULT 1,
                total_price REAL NOT NULL DEFAULT 0,
                payment_method TEXT NOT NULL DEFAULT 'Cash on Pickup',
                status TEXT NOT NULL DEFAULT 'Pending',
                pickup_address TEXT NOT NULL DEFAULT '',
                pickup_notes TEXT NOT NULL DEFAULT '',
                created_at TEXT NOT NULL,
                synced_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS audit_logs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                admin_id TEXT NOT NULL,
                action TEXT NOT NULL,
                target_type TEXT NOT NULL,
                target_id TEXT NOT NULL,
                created_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS community_posts (
                id TEXT PRIMARY KEY,
                author_id TEXT NOT NULL REFERENCES users(id),
                content TEXT NOT NULL,
                created_at TEXT NOT NULL,
                removed_at TEXT
            );
            CREATE TABLE IF NOT EXISTS community_comments (
                id TEXT PRIMARY KEY,
                post_id TEXT NOT NULL REFERENCES community_posts(id),
                author_id TEXT NOT NULL REFERENCES users(id),
                content TEXT NOT NULL,
                created_at TEXT NOT NULL,
                removed_at TEXT
            );
            CREATE TABLE IF NOT EXISTS feedback (
                id TEXT PRIMARY KEY,
                user_id TEXT NOT NULL REFERENCES users(id),
                rating INTEGER NOT NULL CHECK (rating BETWEEN 1 AND 5),
                title TEXT NOT NULL,
                message TEXT NOT NULL,
                image_data TEXT,
                status TEXT NOT NULL DEFAULT 'Pending'
                    CHECK (status IN ('Pending', 'Reviewed', 'Resolved')),
                created_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_feedback_created
                ON feedback(created_at);
            CREATE INDEX IF NOT EXISTS idx_feedback_status
                ON feedback(status);
            CREATE TABLE IF NOT EXISTS managed_recommendations (
                id TEXT PRIMARY KEY,
                kind TEXT NOT NULL CHECK (kind IN ('crop', 'tree')),
                name TEXT NOT NULL,
                data_json TEXT NOT NULL DEFAULT '{}',
                created_at TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                UNIQUE(kind, name)
            );
            CREATE TABLE IF NOT EXISTS platform_settings (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL,
                updated_at TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS report_exports (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                admin_id TEXT NOT NULL,
                report_type TEXT NOT NULL,
                format TEXT NOT NULL,
                created_at TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_users_registered ON users(registered_at);
            CREATE INDEX IF NOT EXISTS idx_listings_created ON listings(created_at);
            CREATE INDEX IF NOT EXISTS idx_listings_owner ON listings(owner_id);
            CREATE INDEX IF NOT EXISTS idx_audit_created ON audit_logs(created_at);
            CREATE INDEX IF NOT EXISTS idx_nurseries_status ON nurseries(approval_status);
            CREATE INDEX IF NOT EXISTS idx_orders_status ON plant_orders(status);
            """
        )
        _ensure_column(db, "users", "deleted_at", "TEXT")
        _ensure_column(db, "nursery_plants", "removed_at", "TEXT")
        _ensure_column(
            db, "nursery_plants", "moderation_note", "TEXT NOT NULL DEFAULT ''"
        )
        for column, definition in (
            ("name", "TEXT NOT NULL DEFAULT ''"),
            ("skills_json", "TEXT NOT NULL DEFAULT '[]'"),
            ("services_json", "TEXT NOT NULL DEFAULT '[]'"),
            ("experience_years", "INTEGER NOT NULL DEFAULT 0"),
            ("location", "TEXT NOT NULL DEFAULT ''"),
            ("availability", "INTEGER NOT NULL DEFAULT 1"),
            ("description", "TEXT NOT NULL DEFAULT ''"),
            ("profile_image", "TEXT NOT NULL DEFAULT ''"),
            ("phone", "TEXT NOT NULL DEFAULT ''"),
            ("whatsapp", "TEXT NOT NULL DEFAULT ''"),
            ("address", "TEXT NOT NULL DEFAULT ''"),
        ):
            _ensure_column(db, "farmer_profiles", column, definition)
        email = os.getenv("ADMIN_BOOTSTRAP_EMAIL", "").strip().lower()
        password = os.getenv("ADMIN_BOOTSTRAP_PASSWORD", "")
        if email and password:
            salt = secrets.token_bytes(16)
            password_hash = _password_hash(password, salt)
            db.execute(
                """
                INSERT INTO admin_users(email, password_hash, password_salt, role, created_at)
                VALUES (?, ?, ?, 'superadmin', ?)
                ON CONFLICT(email) DO NOTHING
                """,
                (email, password_hash, salt.hex(), _now()),
            )


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


def _ensure_column(
    db: sqlite3.Connection, table: str, column: str, definition: str
) -> None:
    columns = {
        row["name"] for row in db.execute(f"PRAGMA table_info({table})").fetchall()
    }
    if column not in columns:
        db.execute(f"ALTER TABLE {table} ADD COLUMN {column} {definition}")


def _password_hash(password: str, salt: bytes) -> str:
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt, PASSWORD_ITERATIONS
    ).hex()


def _hash_token(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def _issue_session(subject: str, kind: str) -> tuple[str, str]:
    token = secrets.token_urlsafe(32)
    expires_at = datetime.now(timezone.utc) + timedelta(hours=SESSION_HOURS)
    with _connect() as db:
        db.execute(
            "INSERT INTO sessions(token_hash, subject, kind, expires_at) VALUES (?, ?, ?, ?)",
            (_hash_token(token), subject, kind, expires_at.isoformat()),
        )
    return token, expires_at.isoformat()


def _session(token: str, kind: str) -> sqlite3.Row | None:
    with _connect() as db:
        row = db.execute(
            """
            SELECT s.subject, s.kind, s.expires_at,
                   CASE WHEN s.kind = 'admin' THEN a.role ELSE u.status END AS access,
                   u.deleted_at AS deleted_at
            FROM sessions s
            LEFT JOIN admin_users a ON s.kind = 'admin' AND a.email = s.subject
            LEFT JOIN users u ON s.kind = 'user' AND u.id = s.subject
            WHERE s.token_hash = ? AND s.kind = ?
            """,
            (_hash_token(token), kind),
        ).fetchone()
        if row is None:
            return None
        if datetime.fromisoformat(row["expires_at"]) <= datetime.now(timezone.utc):
            db.execute("DELETE FROM sessions WHERE token_hash = ?", (_hash_token(token),))
            return None
        if kind == "user" and (row["access"] != "active" or row["deleted_at"]):
            return None
        return row


def _admin(request: Request) -> sqlite3.Row:
    token = request.cookies.get(COOKIE_NAME, "")
    row = _session(token, "admin") if token else None
    if row is None or row["access"] not in {"admin", "superadmin"}:
        raise HTTPException(status_code=401, detail="Admin authentication required.")
    return row


def _user(authorization: str | None) -> sqlite3.Row:
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(status_code=401, detail="User authentication required.")
    row = _session(authorization[7:].strip(), "user")
    if row is None:
        raise HTTPException(status_code=401, detail="User session is invalid or inactive.")
    return row


def _admin_action(
    admin_id: str, action: str, target_type: str, target_id: str
) -> None:
    with _connect() as db:
        db.execute(
            "INSERT INTO audit_logs(admin_id, action, target_type, target_id, created_at) "
            "VALUES (?, ?, ?, ?, ?)",
            (admin_id, action, target_type, target_id, _now()),
        )


class MobileAccountSync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=1, max_length=256)
    name: str = Field(min_length=1, max_length=160)
    phone: str = Field(default="", max_length=64)
    whatsapp_number: str = Field(default="", max_length=64)
    address: str = Field(default="", max_length=500)
    location: str = Field(default="", max_length=250)
    registered_at: str = Field(min_length=10, max_length=64)


class AdminLogin(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=1, max_length=256)


class AdminPasswordChange(BaseModel):
    model_config = ConfigDict(extra="forbid")

    current_password: str = Field(min_length=1, max_length=256)
    new_password: str = Field(min_length=12, max_length=256)


class MobileProfile(BaseModel):
    model_config = ConfigDict(extra="forbid")

    email: str = Field(min_length=3, max_length=254)
    name: str = Field(min_length=1, max_length=160)
    phone: str = Field(default="", max_length=64)
    whatsapp_number: str = Field(default="", max_length=64)
    address: str = Field(default="", max_length=500)
    location: str = Field(default="", max_length=250)


class MobilePasswordChange(BaseModel):
    model_config = ConfigDict(extra="forbid")

    new_password: str = Field(min_length=1, max_length=256)


class FarmerProfileSync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=120)
    name: str = Field(default="", max_length=160)
    skills: list[str] = Field(default_factory=list, max_length=30)
    services: list[str] = Field(default_factory=list, max_length=30)
    experienceYears: int = Field(default=0, ge=0, le=80)
    location: str = Field(default="", max_length=250)
    availability: bool = True
    description: str = Field(default="", max_length=4000)
    profileImage: str = Field(default="", max_length=2000)
    phone: str = Field(default="", max_length=64)
    whatsapp: str = Field(default="", max_length=64)
    address: str = Field(default="", max_length=500)


class FeedbackCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    rating: int = Field(ge=1, le=5)
    title: str = Field(min_length=1, max_length=160)
    message: str = Field(min_length=1, max_length=4000)
    image_data: str | None = Field(default=None, max_length=3_000_000)


class FeedbackStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: Literal["Pending", "Reviewed", "Resolved"]


class ListingSync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=120)
    title: str = Field(min_length=1, max_length=250)
    description: str = Field(default="", max_length=8000)
    images: list[str] = Field(default_factory=list, max_length=12)
    location: str = Field(default="", max_length=500)
    acreage: str = Field(default="", max_length=80)
    soil_type: str = Field(default="", max_length=120)
    water_source: str = Field(default="", max_length=250)
    preferred_crop: str = Field(default="", max_length=250)
    status: str = Field(default="Available", max_length=40)
    created_at: str


class NurserySync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=120)
    nurseryName: str = Field(min_length=1, max_length=250)
    ownerName: str = Field(default="", max_length=160)
    phone: str = Field(default="", max_length=64)
    address: str = Field(default="", max_length=500)
    city: str = Field(default="", max_length=120)
    latitude: float = 31.5204
    longitude: float = 74.3587
    description: str = Field(default="", max_length=5000)
    openingHours: str = Field(default="", max_length=250)
    image: str = Field(default="", max_length=500)
    approvalStatus: str = Field(default="Pending", max_length=20)
    rating: float = Field(default=0, ge=0, le=5)
    reviewsCount: int = Field(default=0, ge=0)
    createdAt: str


class PlantSync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=120)
    nurseryId: str = Field(min_length=1, max_length=120)
    nurseryName: str = Field(default="", max_length=250)
    name: str = Field(min_length=1, max_length=250)
    scientificName: str = Field(default="", max_length=250)
    category: str = Field(default="", max_length=120)
    price: float = Field(default=0, ge=0)
    quantity: int = Field(default=0, ge=0)
    height: str = Field(default="", max_length=120)
    description: str = Field(default="", max_length=5000)
    images: list[str] = Field(default_factory=list, max_length=12)
    availability: bool = True
    rating: float = Field(default=0, ge=0, le=5)
    createdAt: str


class PlantOrderSync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=120)
    buyerName: str = Field(min_length=1, max_length=160)
    buyerPhone: str = Field(default="", max_length=64)
    nurseryId: str = Field(min_length=1, max_length=120)
    nurseryName: str = Field(min_length=1, max_length=250)
    plantId: str = Field(min_length=1, max_length=120)
    plantName: str = Field(min_length=1, max_length=250)
    plantImage: str = Field(default="", max_length=500)
    quantity: int = Field(default=1, ge=1)
    totalPrice: float = Field(default=0, ge=0)
    paymentMethod: str = Field(default="Cash on Pickup", max_length=40)
    status: str = Field(default="Pending", max_length=40)
    pickupAddress: str = Field(default="", max_length=500)
    pickupNotes: str | None = Field(default=None, max_length=500)
    createdAt: str


class AdminOrderStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    status: Literal[
        "Pending",
        "Accepted",
        "Ready for Pickup",
        "Completed",
        "Cancelled",
    ]


class CommunityPostSync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=120)
    content: str = Field(min_length=1, max_length=8000)
    created_at: str = Field(min_length=10, max_length=64)


class CommunityCommentSync(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=120)
    post_id: str = Field(min_length=1, max_length=120)
    content: str = Field(min_length=1, max_length=4000)
    created_at: str = Field(min_length=10, max_length=64)


class PlatformSettingsUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    platform_name: str = Field(min_length=1, max_length=120)
    contact_email: str = Field(default="", max_length=254)
    contact_phone: str = Field(default="", max_length=64)
    logo_url: str = Field(default="", max_length=1000)
    banner_url: str = Field(default="", max_length=1000)
    maintenance_mode: bool = False


class ManagedRecommendation(BaseModel):
    model_config = ConfigDict(extra="forbid")

    kind: str = Field(pattern="^(crop|tree)$")
    name: str = Field(min_length=1, max_length=160)
    data: dict[str, Any] = Field(default_factory=dict)


def _catalog(path: Path) -> list[dict[str, str]]:
    try:
        with path.open(encoding="utf-8-sig", newline="") as stream:
            return [
                {key: (value or "").strip() for key, value in row.items() if key}
                for row in csv.DictReader(stream)
            ]
    except FileNotFoundError:
        return []


def _crop_categories(path: Path) -> list[dict[str, Any]]:
    try:
        with path.open(encoding="utf-8-sig", newline="") as stream:
            grouped: dict[str, dict[str, Any]] = {}
            for row in csv.DictReader(stream):
                name = (row.get("Crop") or "").strip()
                if not name:
                    continue
                category = grouped.setdefault(
                    name,
                    {
                        "crop_name": name,
                        "observations": 0,
                        "seasons": set(),
                        "temperature_min": None,
                        "temperature_max": None,
                        "rainfall_min": None,
                        "rainfall_max": None,
                    },
                )
                category["observations"] += 1
                season = (row.get("Season") or "").strip()
                if season:
                    category["seasons"].add(season)
                for source, low_key, high_key in (
                    ("Temperature", "temperature_min", "temperature_max"),
                    ("Rainfall", "rainfall_min", "rainfall_max"),
                ):
                    try:
                        value = float(row[source])
                    except (KeyError, TypeError, ValueError):
                        continue
                    low = category[low_key]
                    high = category[high_key]
                    category[low_key] = value if low is None else min(low, value)
                    category[high_key] = value if high is None else max(high, value)
            return [
                {**category, "seasons": sorted(category["seasons"])}
                for category in sorted(grouped.values(), key=lambda item: item["crop_name"].casefold())
            ]
    except FileNotFoundError:
        return []


def _date_filter(
    query: str | None,
    field: str,
    params: list[Any],
    *,
    after: bool = True,
) -> str:
    if not query:
        return ""
    try:
        parsed = datetime.fromisoformat(query.replace("Z", "+00:00"))
    except ValueError as exc:
        raise HTTPException(status_code=422, detail="Invalid date filter.") from exc
    if after:
        params.append(parsed.isoformat())
        operator = ">="
    elif len(query) == 10:
        params.append((parsed + timedelta(days=1)).date().isoformat())
        operator = "<"
    else:
        params.append(parsed.isoformat())
        operator = "<="
    return f" AND {field} {operator} ?"


def _safe_csv_value(value: Any) -> Any:
    if not isinstance(value, str):
        return value
    if value.lstrip(" \t\r\n").startswith(("=", "+", "-", "@")):
        return f"'{value}"
    return value


@router.get("/admin", response_class=HTMLResponse)
async def admin_page() -> HTMLResponse:
    page = Path(__file__).with_name("admin.html")
    return HTMLResponse(page.read_text(encoding="utf-8"))


@router.get("/admin/login-background.webp", include_in_schema=False)
async def admin_login_background() -> FileResponse:
    image = Path(__file__).with_name("admin-login-background.webp")
    return FileResponse(
        image,
        media_type="image/webp",
        headers={"Cache-Control": "public, max-age=86400"},
    )


@router.post("/api/admin/login")
async def admin_login(
    payload: AdminLogin,
    request: Request,
    response: Response,
) -> dict[str, str]:
    remote = request.client.host if request.client else "unknown"
    failures, reset_at = _login_failures.get(remote, (0, 0.0))
    now = time.monotonic()
    if now < reset_at and failures >= 10:
        raise HTTPException(status_code=429, detail="Too many login attempts.")
    if now >= reset_at:
        failures, reset_at = 0, now + 600
    email = payload.email.strip().lower()
    with _connect() as db:
        row = db.execute(
            "SELECT email, password_hash, password_salt, role FROM admin_users WHERE email = ?",
            (email,),
        ).fetchone()
    valid = row is not None and hmac.compare_digest(
        _password_hash(payload.password, bytes.fromhex(row["password_salt"])),
        row["password_hash"],
    )
    if not valid:
        _login_failures[remote] = (failures + 1, reset_at)
        raise HTTPException(status_code=401, detail="Invalid admin credentials.")
    _login_failures.pop(remote, None)
    token, expires_at = _issue_session(row["email"], "admin")
    response.set_cookie(
        COOKIE_NAME,
        token,
        httponly=True,
        secure=os.getenv("ADMIN_COOKIE_SECURE", "0") == "1",
        samesite="strict",
        max_age=SESSION_HOURS * 3600,
        path="/",
    )
    _admin_action(row["email"], "admin_login", "admin", row["email"])
    return {"role": row["role"], "expires_at": expires_at}


@router.post("/api/admin/password")
async def change_admin_password(
    payload: AdminPasswordChange,
    request: Request,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, bool]:
    with _connect() as db:
        row = db.execute(
            "SELECT password_hash, password_salt FROM admin_users WHERE email = ?",
            (admin["subject"],),
        ).fetchone()
        if row is None or not hmac.compare_digest(
            _password_hash(
                payload.current_password, bytes.fromhex(row["password_salt"])
            ),
            row["password_hash"],
        ):
            raise HTTPException(status_code=401, detail="Current password is incorrect.")
        salt = secrets.token_bytes(16)
        db.execute(
            "UPDATE admin_users SET password_hash = ?, password_salt = ? WHERE email = ?",
            (_password_hash(payload.new_password, salt), salt.hex(), admin["subject"]),
        )
        current_token = request.cookies.get(COOKIE_NAME, "")
        db.execute(
            "DELETE FROM sessions WHERE subject = ? AND kind = 'admin' AND token_hash != ?",
            (admin["subject"], _hash_token(current_token)),
        )
    _admin_action(admin["subject"], "admin_password_changed", "admin", admin["subject"])
    return {"updated": True}


@router.post("/api/admin/logout")
async def admin_logout(request: Request, response: Response) -> dict[str, bool]:
    token = request.cookies.get(COOKIE_NAME, "")
    if token:
        session = _session(token, "admin")
        with _connect() as db:
            db.execute("DELETE FROM sessions WHERE token_hash = ?", (_hash_token(token),))
        if session is not None:
            _admin_action(
                session["subject"], "admin_logout", "admin", session["subject"]
            )
    response.delete_cookie(COOKIE_NAME, path="/", httponly=True, samesite="strict")
    return {"logged_out": True}


@router.get("/api/admin/session")
async def admin_session(admin: Annotated[sqlite3.Row, Depends(_admin)]) -> dict[str, str]:
    return {"email": admin["subject"], "role": admin["access"]}


@router.post("/api/mobile/auth/sync")
async def mobile_auth_sync(payload: MobileAccountSync) -> dict[str, str]:
    email = payload.email.strip().lower()
    if "@" not in email:
        raise HTTPException(status_code=422, detail="A valid email is required.")
    try:
        registered_at = datetime.fromisoformat(
            payload.registered_at.replace("Z", "+00:00")
        ).astimezone(timezone.utc).isoformat()
    except ValueError as exc:
        raise HTTPException(status_code=422, detail="Invalid registration date.") from exc
    role = "user"
    with _connect() as db:
        row = db.execute(
            "SELECT id, password_hash, password_salt, status, deleted_at FROM users WHERE email = ?",
            (email,),
        ).fetchone()
        if row is None:
            salt = secrets.token_bytes(16)
            user_id = secrets.token_urlsafe(18)
            db.execute(
                """
                INSERT INTO users(
                    id, email, name, role, phone, whatsapp_number, address, location,
                    registered_at, password_hash, password_salt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    user_id,
                    email,
                    payload.name.strip(),
                    role,
                    payload.phone.strip(),
                    payload.whatsapp_number.strip(),
                    payload.address.strip(),
                    payload.location.strip(),
                    registered_at,
                    _password_hash(payload.password, salt),
                    salt.hex(),
                ),
            )
        else:
            if row["status"] != "active" or row["deleted_at"]:
                raise HTTPException(status_code=403, detail="This account is suspended.")
            if not hmac.compare_digest(
                _password_hash(payload.password, bytes.fromhex(row["password_salt"])),
                row["password_hash"],
            ):
                raise HTTPException(status_code=401, detail="Central account credentials do not match.")
            user_id = row["id"]
            db.execute(
                """
                UPDATE users
                SET name = ?, phone = ?, whatsapp_number = ?, address = ?, location = ?
                WHERE id = ?
                """,
                (
                    payload.name.strip(),
                    payload.phone.strip(),
                    payload.whatsapp_number.strip(),
                    payload.address.strip(),
                    payload.location.strip(),
                    user_id,
                ),
            )
    token, expires_at = _issue_session(user_id, "user")
    return {"access_token": token, "expires_at": expires_at}


@router.put("/api/mobile/profile")
async def update_mobile_profile(
    payload: MobileProfile,
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, bool]:
    user = _user(authorization)
    email = payload.email.strip().lower()
    if "@" not in email:
        raise HTTPException(status_code=422, detail="A valid email is required.")
    with _connect() as db:
        try:
            db.execute(
                """
                UPDATE users
                SET email = ?, name = ?, phone = ?, whatsapp_number = ?, address = ?, location = ?
                WHERE id = ?
                """,
                (
                    email,
                    payload.name.strip(),
                    payload.phone.strip(),
                    payload.whatsapp_number.strip(),
                    payload.address.strip(),
                    payload.location.strip(),
                    user["subject"],
                ),
            )
        except sqlite3.IntegrityError as exc:
            raise HTTPException(status_code=409, detail="Email is already registered.") from exc
    return {"updated": True}


@router.post("/api/mobile/logout")
async def mobile_logout(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, bool]:
    if authorization and authorization.startswith("Bearer "):
        token = authorization[7:].strip()
        with _connect() as db:
            db.execute(
                "DELETE FROM sessions WHERE token_hash = ? AND kind = 'user'",
                (_hash_token(token),),
            )
    return {"logged_out": True}


@router.post("/api/mobile/password")
async def change_mobile_password(
    payload: MobilePasswordChange,
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, bool]:
    user = _user(authorization)
    salt = secrets.token_bytes(16)
    with _connect() as db:
        db.execute(
            "UPDATE users SET password_hash = ?, password_salt = ? WHERE id = ?",
            (_password_hash(payload.new_password, salt), salt.hex(), user["subject"]),
        )
    return {"updated": True}


@router.get("/api/mobile/session")
async def mobile_session(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, str]:
    user = _user(authorization)
    return {"user_id": user["subject"]}


@router.post("/api/mobile/listings/sync")
async def sync_mobile_listings(
    payload: list[ListingSync],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    user = _user(authorization)
    synced = 0
    with _connect() as db:
        for listing in payload:
            if listing.id in SAMPLE_LISTING_IDS:
                continue
            db.execute(
                """
                INSERT INTO listings(
                    id, owner_id, title, description, images_json, location, acreage,
                    soil_type, water_source, preferred_crop, listing_status, created_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    owner_id = excluded.owner_id,
                    title = excluded.title,
                    description = excluded.description,
                    images_json = excluded.images_json,
                    location = excluded.location,
                    acreage = excluded.acreage,
                    soil_type = excluded.soil_type,
                    water_source = excluded.water_source,
                    preferred_crop = excluded.preferred_crop,
                    listing_status = excluded.listing_status
                WHERE listings.owner_id = excluded.owner_id
                """,
                (
                    listing.id,
                    user["subject"],
                    listing.title.strip(),
                    listing.description.strip(),
                    json.dumps(
                        [
                            image
                            for image in listing.images
                            if image.startswith(("https://", "http://"))
                        ]
                    ),
                    listing.location.strip(),
                    listing.acreage.strip(),
                    listing.soil_type.strip(),
                    listing.water_source.strip(),
                    listing.preferred_crop.strip(),
                    listing.status.strip(),
                    listing.created_at,
                ),
            )
            synced += 1
    return {"synced": synced}


@router.post("/api/mobile/farmers/sync")
async def sync_mobile_farmers(
    payload: list[FarmerProfileSync],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    user = _user(authorization)
    with _connect() as db:
        for farmer in payload:
            db.execute(
                """
                INSERT INTO farmer_profiles(
                    farmer_id, owner_id, name, skills_json, services_json,
                    experience_years, location, availability, description,
                    profile_image, phone, whatsapp, address, synced_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(farmer_id) DO UPDATE SET
                    name = excluded.name,
                    skills_json = excluded.skills_json,
                    services_json = excluded.services_json,
                    experience_years = excluded.experience_years,
                    location = excluded.location,
                    availability = excluded.availability,
                    description = excluded.description,
                    profile_image = excluded.profile_image,
                    phone = excluded.phone,
                    whatsapp = excluded.whatsapp,
                    address = excluded.address,
                    synced_at = excluded.synced_at
                WHERE farmer_profiles.owner_id = excluded.owner_id
                """,
                (
                    farmer.id,
                    user["subject"],
                    farmer.name.strip(),
                    json.dumps(farmer.skills),
                    json.dumps(farmer.services),
                    farmer.experienceYears,
                    farmer.location.strip(),
                    int(farmer.availability),
                    farmer.description.strip(),
                    farmer.profileImage.strip(),
                    farmer.phone.strip(),
                    farmer.whatsapp.strip(),
                    farmer.address.strip(),
                    _now(),
                ),
            )
        if payload:
            db.execute(
                "UPDATE users SET role = 'farmer' WHERE id = ?",
                (user["subject"],),
            )
        total = db.execute(
            "SELECT COUNT(DISTINCT owner_id) FROM farmer_profiles"
        ).fetchone()[0]
    return {"synced": len(payload), "total_farmers": total}


@router.post("/api/mobile/nurseries/sync")
async def sync_mobile_nurseries(
    payload: list[NurserySync],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    user = _user(authorization)
    synced = 0
    with _connect() as db:
        for nursery in payload:
            db.execute(
                """
                INSERT INTO nurseries(
                    id, owner_id, nursery_name, owner_name, phone, address, city,
                    latitude, longitude, description, opening_hours, image,
                    approval_status, rating, reviews_count, created_at, synced_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'Pending', ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    owner_id = excluded.owner_id,
                    nursery_name = excluded.nursery_name,
                    owner_name = excluded.owner_name,
                    phone = excluded.phone,
                    address = excluded.address,
                    city = excluded.city,
                    latitude = excluded.latitude,
                    longitude = excluded.longitude,
                    description = excluded.description,
                    opening_hours = excluded.opening_hours,
                    image = excluded.image,
                    rating = excluded.rating,
                    reviews_count = excluded.reviews_count,
                    synced_at = excluded.synced_at
                WHERE nurseries.owner_id = excluded.owner_id
                """,
                (
                    nursery.id, user["subject"], nursery.nurseryName.strip(),
                    nursery.ownerName.strip(), nursery.phone.strip(),
                    nursery.address.strip(), nursery.city.strip(),
                    nursery.latitude, nursery.longitude, nursery.description.strip(),
                    nursery.openingHours.strip(), nursery.image.strip(),
                    nursery.rating, nursery.reviewsCount, nursery.createdAt,
                    _now(),
                ),
            )
            synced += 1
    return {"synced": synced}


@router.get("/api/mobile/nursery/status")
async def mobile_nursery_status(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, Any]:
    user = _user(authorization)
    with _connect() as db:
        row = db.execute(
            "SELECT id, approval_status, moderation_note FROM nurseries "
            "WHERE owner_id = ? ORDER BY created_at DESC LIMIT 1",
            (user["subject"],),
        ).fetchone()
    if row is None:
        return {"registered": False}
    return {"registered": True, **dict(row)}


@router.post("/api/mobile/plants/sync")
async def sync_mobile_plants(
    payload: list[PlantSync],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    user = _user(authorization)
    synced = 0
    with _connect() as db:
        for plant in payload:
            nursery = db.execute(
                "SELECT id FROM nurseries WHERE id = ? AND owner_id = ?",
                (plant.nurseryId, user["subject"]),
            ).fetchone()
            if nursery is None:
                continue
            db.execute(
                """
                INSERT INTO nursery_plants(
                    id, nursery_id, owner_id, nursery_name, name, scientific_name,
                    category, price, quantity, height, description, images_json,
                    availability, rating, created_at, synced_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    nursery_id = excluded.nursery_id,
                    owner_id = excluded.owner_id,
                    nursery_name = excluded.nursery_name,
                    name = excluded.name,
                    scientific_name = excluded.scientific_name,
                    category = excluded.category,
                    price = excluded.price,
                    quantity = excluded.quantity,
                    height = excluded.height,
                    description = excluded.description,
                    images_json = excluded.images_json,
                    availability = excluded.availability,
                    rating = excluded.rating,
                    synced_at = excluded.synced_at
                    WHERE nursery_plants.owner_id = excluded.owner_id
                      AND nursery_plants.removed_at IS NULL
                """,
                (
                    plant.id, plant.nurseryId, user["subject"],
                    plant.nurseryName.strip(), plant.name.strip(),
                    plant.scientificName.strip(), plant.category.strip(),
                    plant.price, plant.quantity, plant.height.strip(),
                    plant.description.strip(),
                    json.dumps([image for image in plant.images if image.startswith(("https://", "http://"))]),
                    1 if plant.availability else 0, plant.rating,
                    plant.createdAt, _now(),
                ),
            )
            synced += 1
    return {"synced": synced}


@router.post("/api/mobile/orders/sync")
async def sync_mobile_orders(
    payload: list[PlantOrderSync],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    user = _user(authorization)
    synced = 0
    with _connect() as db:
        for order in payload:
            if order.paymentMethod.strip().casefold() != "cash on pickup":
                raise HTTPException(
                    status_code=422,
                    detail="Only Cash on Pickup orders are supported.",
                )
            db.execute(
                """
                INSERT INTO plant_orders(
                    id, buyer_id, buyer_name, buyer_phone, nursery_id, nursery_name,
                    plant_id, plant_name, plant_image, quantity, total_price,
                    payment_method, status, pickup_address, pickup_notes,
                    created_at, synced_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'Cash on Pickup', 'Pending', ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    buyer_name = excluded.buyer_name,
                    buyer_phone = excluded.buyer_phone,
                    nursery_name = excluded.nursery_name,
                    plant_name = excluded.plant_name,
                    plant_image = excluded.plant_image,
                    quantity = excluded.quantity,
                    total_price = excluded.total_price,
                    pickup_address = excluded.pickup_address,
                    pickup_notes = excluded.pickup_notes,
                    synced_at = excluded.synced_at
                WHERE plant_orders.buyer_id = excluded.buyer_id
                """,
                (
                    order.id, user["subject"], order.buyerName.strip(),
                    order.buyerPhone.strip(), order.nurseryId, order.nurseryName.strip(),
                    order.plantId, order.plantName.strip(), order.plantImage.strip(),
                    order.quantity, order.totalPrice, order.pickupAddress.strip(),
                    (order.pickupNotes or "").strip(), order.createdAt, _now(),
                ),
            )
            synced += 1
    return {"synced": synced}


@router.get("/api/mobile/orders/nursery")
async def mobile_nursery_orders(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, Any]:
    user = _user(authorization)
    with _connect() as db:
        rows = db.execute(
            """
            SELECT o.* FROM plant_orders o
            JOIN nurseries n ON n.id = o.nursery_id
            WHERE n.owner_id = ? ORDER BY o.created_at DESC
            """,
            (user["subject"],),
        ).fetchall()
    return {"items": [dict(row) for row in rows], "total": len(rows)}


@router.get("/api/mobile/orders/mine")
async def mobile_my_orders(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, Any]:
    user = _user(authorization)
    with _connect() as db:
        rows = db.execute(
            "SELECT * FROM plant_orders WHERE buyer_id = ? ORDER BY created_at DESC",
            (user["subject"],),
        ).fetchall()
    return {"items": [dict(row) for row in rows], "total": len(rows)}


@router.post("/api/mobile/orders/{order_id}/status")
async def update_mobile_order_status(
    order_id: str,
    payload: dict[str, str],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, str]:
    user = _user(authorization)
    requested = payload.get("status", "")
    with _connect() as db:
        order = db.execute(
            """
            SELECT o.status FROM plant_orders o
            JOIN nurseries n ON n.id = o.nursery_id
            WHERE o.id = ? AND n.owner_id = ?
            """,
            (order_id, user["subject"]),
        ).fetchone()
        if order is None:
            raise HTTPException(status_code=404, detail="Pickup order not found.")
        transitions = {
            "Pending": {"Accepted", "Cancelled"},
            "Accepted": {"Ready for Pickup", "Cancelled"},
            "Ready for Pickup": {"Completed"},
        }
        if requested not in transitions.get(order["status"], set()):
            raise HTTPException(
                status_code=409,
                detail=f"Cannot move an order from {order['status']} to {requested}.",
            )
        db.execute(
            "UPDATE plant_orders SET status = ?, synced_at = ? WHERE id = ?",
            (requested, _now(), order_id),
        )
    return {"id": order_id, "status": requested}


@router.get("/api/mobile/listings/hidden")
async def hidden_mobile_listings(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, list[str]]:
    user = _user(authorization)
    with _connect() as db:
        rows = db.execute(
            "SELECT id FROM listings WHERE owner_id = ? AND hidden = 1",
            (user["subject"],),
        ).fetchall()
    return {"ids": [row["id"] for row in rows]}


@router.get("/api/mobile/nurseries/approved")
async def approved_mobile_nurseries(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, list[dict[str, Any]]]:
    _user(authorization)
    with _connect() as db:
        rows = db.execute(
            "SELECT * FROM nurseries WHERE approval_status = 'Approved' ORDER BY created_at DESC"
        ).fetchall()
    return {"items": [dict(row) for row in rows]}


@router.post("/api/mobile/community/posts/sync")
async def sync_mobile_community_posts(
    payload: list[CommunityPostSync],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    user = _user(authorization)
    with _connect() as db:
        for post in payload:
            db.execute(
                """
                INSERT INTO community_posts(id, author_id, content, created_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET content = excluded.content
                WHERE community_posts.author_id = excluded.author_id
                  AND community_posts.removed_at IS NULL
                """,
                (post.id, user["subject"], post.content.strip(), post.created_at),
            )
    return {"synced": len(payload)}


@router.post("/api/mobile/community/comments/sync")
async def sync_mobile_community_comments(
    payload: list[CommunityCommentSync],
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    user = _user(authorization)
    with _connect() as db:
        for comment in payload:
            post = db.execute(
                "SELECT 1 FROM community_posts WHERE id = ? AND removed_at IS NULL",
                (comment.post_id,),
            ).fetchone()
            if post is None:
                raise HTTPException(status_code=404, detail="Community post not found.")
            db.execute(
                """
                INSERT INTO community_comments(
                    id, post_id, author_id, content, created_at
                ) VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET content = excluded.content
                WHERE community_comments.author_id = excluded.author_id
                  AND community_comments.removed_at IS NULL
                """,
                (
                    comment.id, comment.post_id, user["subject"],
                    comment.content.strip(), comment.created_at,
                ),
            )
    return {"synced": len(payload)}


@router.get("/api/mobile/plants/marketplace")
async def marketplace_mobile_plants(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, list[dict[str, Any]]]:
    _user(authorization)
    with _connect() as db:
        rows = db.execute(
            """
            SELECT p.*
            FROM nursery_plants p
            JOIN nurseries n ON n.id = p.nursery_id
            WHERE n.approval_status = 'Approved'
              AND p.availability = 1
              AND p.quantity > 0
              AND p.removed_at IS NULL
            ORDER BY p.created_at DESC
            """,
        ).fetchall()
    items = []
    for row in rows:
        item = dict(row)
        item["images"] = json.loads(item.pop("images_json"))
        item["availability"] = bool(item["availability"])
        items.append(item)
    return {"items": items}


@router.delete("/api/mobile/plants/{plant_id}")
async def delete_mobile_plant(
    plant_id: str,
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, bool]:
    user = _user(authorization)
    with _connect() as db:
        db.execute(
            "DELETE FROM nursery_plants WHERE id = ? AND owner_id = ?",
            (plant_id, user["subject"]),
        )
    return {"deleted": True}


@router.get("/api/mobile/dashboard/counts")
async def mobile_dashboard_counts(
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, int]:
    _user(authorization)
    with _connect() as db:
        users = db.execute(
            "SELECT COUNT(*) FROM users WHERE deleted_at IS NULL"
        ).fetchone()[0]
        nurseries = db.execute("SELECT COUNT(*) FROM nurseries").fetchone()[0]
        plants = db.execute("SELECT COUNT(*) FROM nursery_plants").fetchone()[0]
        orders = db.execute("SELECT COUNT(*) FROM plant_orders").fetchone()[0]
    return {
        "users": users,
        "nurseries": nurseries,
        "plants": plants,
        "pickup_orders": orders,
    }


@router.delete("/api/mobile/listings/{listing_id}")
async def delete_mobile_listing(
    listing_id: str,
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, bool]:
    user = _user(authorization)
    with _connect() as db:
        db.execute(
            "DELETE FROM listings WHERE id = ? AND owner_id = ?",
            (listing_id, user["subject"]),
        )
    return {"deleted": True}


@router.get("/api/admin/nurseries")
async def list_nurseries(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    status: str = "",
    page: int = 1,
    page_size: int = 25,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    clauses: list[str] = []
    values: list[Any] = []
    if search.strip():
        clauses.append("(n.nursery_name LIKE ? OR n.owner_name LIKE ? OR n.city LIKE ?)")
        values.extend([f"%{search.strip()}%"] * 3)
    if status in {"Pending", "Approved", "Rejected"}:
        clauses.append("n.approval_status = ?")
        values.append(status)
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        total = db.execute(
            f"SELECT COUNT(*) FROM nurseries n{where}", values
        ).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT n.*, u.email AS owner_email
            FROM nurseries n JOIN users u ON u.id = n.owner_id
            {where}
            ORDER BY n.created_at DESC LIMIT ? OFFSET ?
            """,
            [*values, page_size, (page - 1) * page_size],
        ).fetchall()
    return {
        "items": [dict(row) for row in rows],
        "total": total,
        "page": page,
        "page_size": page_size,
    }


@router.post("/api/admin/nurseries/{nursery_id}/approval")
async def moderate_nursery(
    nursery_id: str,
    payload: dict[str, str],
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, str]:
    action = payload.get("action", "").lower()
    status = {"approve": "Approved", "reject": "Rejected", "pending": "Pending"}.get(action)
    if status is None:
        raise HTTPException(
            status_code=422,
            detail="Action must be approve, reject, or pending.",
        )
    note = payload.get("note", "").strip()[:500]
    with _connect() as db:
        result = db.execute(
            """
            UPDATE nurseries
            SET approval_status = ?, moderation_note = ?
            WHERE id = ?
            """,
            (status, note if status != "Approved" else "", nursery_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Nursery not found.")
    _admin_action(admin["subject"], f"nursery_{action}", "nursery", nursery_id)
    return {"id": nursery_id, "approval_status": status}


@router.get("/api/admin/nursery-plants")
async def list_nursery_plants(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    status: str = "",
    page: int = 1,
    page_size: int = 50,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    clauses: list[str] = []
    values: list[Any] = []
    if search.strip():
        clauses.append("(p.name LIKE ? OR p.nursery_name LIKE ? OR p.category LIKE ?)")
        values.extend([f"%{search.strip()}%"] * 3)
    if status == "removed":
        clauses.append("p.removed_at IS NOT NULL")
    elif status == "active":
        clauses.append("p.removed_at IS NULL")
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        total = db.execute(
            "SELECT COUNT(*) FROM nursery_plants p JOIN nurseries n ON n.id = p.nursery_id"
            + where,
            values,
        ).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT p.*, n.approval_status
            FROM nursery_plants p
            JOIN nurseries n ON n.id = p.nursery_id
            {where}
            ORDER BY p.created_at DESC LIMIT ? OFFSET ?
            """,
            [*values, page_size, (page - 1) * page_size],
        ).fetchall()
        items = []
        for row in rows:
            item = dict(row)
            item["images"] = json.loads(item.pop("images_json"))
            item["availability"] = bool(item["availability"])
            items.append(item)
    return {
        "items": items,
        "total": total,
        "page": page,
        "page_size": page_size,
    }


@router.delete("/api/admin/nursery-plants/{plant_id}")
async def remove_nursery_plant(
    plant_id: str,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
    note: str = "",
) -> dict[str, Any]:
    with _connect() as db:
        result = db.execute(
            "UPDATE nursery_plants SET availability = 0, removed_at = ?, "
            "moderation_note = ? WHERE id = ? AND removed_at IS NULL",
            (_now(), note.strip()[:500], plant_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Plant listing not found.")
    _admin_action(admin["subject"], "plant_removed", "plant", plant_id)
    return {"id": plant_id, "removed": True}


@router.get("/api/admin/plant-orders")
async def list_plant_orders(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    status: str = "",
    page: int = 1,
    page_size: int = 50,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    clauses: list[str] = []
    values: list[Any] = []
    if search.strip():
        clauses.append(
            "(o.id LIKE ? OR o.buyer_name LIKE ? OR o.nursery_name LIKE ? "
            "OR o.plant_name LIKE ?)"
        )
        values.extend([f"%{search.strip()}%"] * 4)
    if status.strip():
        clauses.append("o.status = ?")
        values.append(status.strip())
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        total = db.execute(
            f"SELECT COUNT(*) FROM plant_orders o{where}", values
        ).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT o.*, u.email AS buyer_email
            FROM plant_orders o
            LEFT JOIN users u ON u.id = o.buyer_id
            {where} ORDER BY o.created_at DESC
            LIMIT ? OFFSET ?
            """,
            [*values, page_size, (page - 1) * page_size],
        ).fetchall()
    items = [{**dict(row), "images": []} for row in rows]
    return {
        "items": items,
        "total": total,
        "page": page,
        "page_size": page_size,
    }


@router.put("/api/admin/plant-orders/{order_id}/status")
async def update_admin_plant_order_status(
    order_id: str,
    payload: AdminOrderStatusUpdate,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, str]:
    with _connect() as db:
        result = db.execute(
            "UPDATE plant_orders SET status = ?, synced_at = ? WHERE id = ?",
            (payload.status, _now(), order_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Pickup order not found.")
    _admin_action(
        admin["subject"],
        "pickup_order_status_updated",
        "pickup_order",
        order_id,
    )
    return {"id": order_id, "status": payload.status}


@router.get("/api/admin/dashboard")
async def dashboard(
    _: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, Any]:
    with _connect() as db:
        counts = db.execute(
            """
            SELECT COALESCE(SUM(CASE WHEN deleted_at IS NULL THEN 1 ELSE 0 END), 0) AS users,
                   SUM(CASE WHEN lower(role) = 'farmer' THEN 1 ELSE 0 END) AS farmers,
                   SUM(CASE WHEN lower(role) = 'gardener' THEN 1 ELSE 0 END) AS gardeners,
                   SUM(CASE WHEN lower(role) = 'landowner' THEN 1 ELSE 0 END) AS landowners,
                   COALESCE(SUM(CASE WHEN status = 'active' AND deleted_at IS NULL THEN 1 ELSE 0 END), 0) AS active_users,
                   COALESCE(SUM(CASE WHEN status = 'suspended' AND deleted_at IS NULL THEN 1 ELSE 0 END), 0) AS suspended_users
            FROM users
            """
        ).fetchone()
        listing_counts = db.execute(
            """
            SELECT COUNT(*) AS total,
                   COALESCE(SUM(CASE WHEN listing_status = 'Available' AND hidden = 0 THEN 1 ELSE 0 END), 0) AS active,
                   COALESCE(SUM(CASE WHEN listing_status != 'Available' OR hidden = 1 THEN 1 ELSE 0 END), 0) AS inactive
            FROM listings
            """
        ).fetchone()
        nursery_counts = db.execute(
            """
            SELECT COUNT(*) AS total,
                   COALESCE(SUM(CASE WHEN approval_status = 'Pending' THEN 1 ELSE 0 END), 0) AS pending,
                   COALESCE(SUM(CASE WHEN approval_status = 'Approved' THEN 1 ELSE 0 END), 0) AS approved,
                   COALESCE(SUM(CASE WHEN approval_status = 'Rejected' THEN 1 ELSE 0 END), 0) AS rejected
            FROM nurseries
            """
        ).fetchone()
        plant_count = db.execute(
            "SELECT COUNT(*) FROM nursery_plants"
        ).fetchone()[0]
        order_counts = db.execute(
            """
            SELECT COUNT(*) AS total,
                   COALESCE(SUM(CASE WHEN status = 'Pending' THEN 1 ELSE 0 END), 0) AS pending,
                   COALESCE(SUM(CASE WHEN status = 'Accepted' THEN 1 ELSE 0 END), 0) AS accepted,
                   COALESCE(SUM(CASE WHEN status = 'Ready for Pickup' THEN 1 ELSE 0 END), 0) AS ready,
                   COALESCE(SUM(CASE WHEN status = 'Completed' THEN 1 ELSE 0 END), 0) AS completed,
                   COALESCE(SUM(CASE WHEN status IN ('Cancelled', 'Rejected') THEN 1 ELSE 0 END), 0) AS cancelled,
                   COALESCE(SUM(CASE WHEN status IN ('Pending', 'Accepted', 'Ready for Pickup') THEN 1 ELSE 0 END), 0) AS active
            FROM plant_orders
            """
        ).fetchone()
        community_counts = db.execute(
            """
            SELECT (SELECT COUNT(*) FROM community_posts WHERE removed_at IS NULL) AS posts,
                   (SELECT COUNT(*) FROM community_comments WHERE removed_at IS NULL) AS comments
            """
        ).fetchone()
        reports_count = db.execute("SELECT COUNT(*) FROM report_exports").fetchone()[0]
        lands_count = db.execute("SELECT COUNT(*) FROM listings").fetchone()[0]
        feedback_count = db.execute("SELECT COUNT(*) FROM feedback").fetchone()[0]
        recent_users = db.execute(
            "SELECT id, name, email, role, registered_at, status FROM users ORDER BY registered_at DESC LIMIT 8"
        ).fetchall()
        recent_listings = db.execute(
            """
            SELECT l.id, l.title, l.location, l.created_at, l.hidden, u.name AS owner_name
            FROM listings l JOIN users u ON u.id = l.owner_id
            ORDER BY l.created_at DESC LIMIT 8
            """
        ).fetchall()
        growth = db.execute(
            """
            SELECT substr(registered_at, 1, 10) AS day, COUNT(*) AS count
            FROM users GROUP BY day ORDER BY day
            """
        ).fetchall()
        roles = db.execute(
            "SELECT role, COUNT(*) AS count FROM users GROUP BY role ORDER BY role"
        ).fetchall()
        farmer_total = db.execute(
            """
            SELECT COUNT(DISTINCT f.owner_id)
            FROM farmer_profiles f JOIN users u ON u.id = f.owner_id
            WHERE u.deleted_at IS NULL
            """
        ).fetchone()[0]
    role_counts = {row["role"].lower(): row["count"] for row in roles}
    counts_dict = dict(counts)
    counts_dict["farmers"] = farmer_total
    for role, key in (
        ("gardener", "gardeners"),
        ("landowner", "landowners"),
    ):
        counts_dict[key] = role_counts.get(role)
    return {
        "users": counts_dict,
        "listings": dict(listing_counts),
        "nurseries": dict(nursery_counts),
        "plants": {"total": plant_count},
        "orders": dict(order_counts),
        "community": dict(community_counts),
        "lands": {"total": lands_count},
        "feedback": {"total": feedback_count},
        "reports": {"total": reports_count},
        "recent_users": [dict(row) for row in recent_users],
        "recent_listings": [dict(row) for row in recent_listings],
        "growth": [dict(row) for row in growth],
        "roles": [dict(row) for row in roles],
    }


@router.get("/api/admin/users")
async def list_users(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    role: str = "",
    status: str = "",
    page: int = 1,
    page_size: int = 25,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    clauses: list[str] = []
    values: list[Any] = []
    if search.strip():
        clauses.append("(name LIKE ? OR email LIKE ?)")
        values.extend([f"%{search.strip()}%", f"%{search.strip()}%"])
    if role.strip():
        clauses.append("role = ?")
        values.append(role.strip())
    if status in {"active", "suspended"}:
        clauses.append("status = ?")
        values.append(status)
        clauses.append("deleted_at IS NULL")
    elif status == "deleted":
        clauses.append("deleted_at IS NOT NULL")
    elif not status:
        clauses.append("deleted_at IS NULL")
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        total = db.execute(f"SELECT COUNT(*) FROM users{where}", values).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT id, name, email, role, phone, whatsapp_number, address,
                   location, registered_at, status, deleted_at
            FROM users{where} ORDER BY registered_at DESC LIMIT ? OFFSET ?
            """,
            [*values, page_size, (page - 1) * page_size],
        ).fetchall()
        roles = db.execute(
            "SELECT DISTINCT role FROM users WHERE deleted_at IS NULL ORDER BY role"
        ).fetchall()
    return {
        "items": [dict(row) for row in rows],
        "total": total,
        "page": page,
        "page_size": page_size,
        "roles": [row["role"] for row in roles],
    }


@router.post("/api/admin/users/{user_id}/status")
async def set_user_status(
    user_id: str,
    payload: dict[str, str],
    request: Request,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, str]:
    status = payload.get("status", "")
    if status not in {"active", "suspended"}:
        raise HTTPException(status_code=422, detail="Status must be active or suspended.")
    with _connect() as db:
        result = db.execute(
            "UPDATE users SET status = ?, deleted_at = NULL WHERE id = ?",
            (status, user_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="User not found.")
        if status == "suspended":
            db.execute("DELETE FROM sessions WHERE subject = ? AND kind = 'user'", (user_id,))
    _admin_action(admin["subject"], f"user_{status}", "user", user_id)
    return {"id": user_id, "status": status}


@router.delete("/api/admin/users/{user_id}")
async def soft_delete_user(
    user_id: str,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, str]:
    with _connect() as db:
        result = db.execute(
            "UPDATE users SET deleted_at = ?, status = 'suspended' "
            "WHERE id = ? AND deleted_at IS NULL",
            (_now(), user_id),
        )
        if result.rowcount == 0:
            exists = db.execute(
                "SELECT 1 FROM users WHERE id = ?", (user_id,)
            ).fetchone()
            if exists is None:
                raise HTTPException(status_code=404, detail="User not found.")
            raise HTTPException(status_code=409, detail="User is already deleted.")
        db.execute(
            "DELETE FROM sessions WHERE subject = ? AND kind = 'user'", (user_id,)
        )
    _admin_action(admin["subject"], "user_deleted", "user", user_id)
    return {"id": user_id, "status": "deleted"}


@router.get("/api/admin/community/posts")
async def list_community_posts(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    include_removed: bool = False,
    role: str = "",
) -> dict[str, Any]:
    clauses: list[str] = []
    values: list[Any] = []
    if not include_removed:
        clauses.append("p.removed_at IS NULL")
    if search.strip():
        clauses.append("(p.content LIKE ? OR u.name LIKE ? OR u.email LIKE ?)")
        values.extend([f"%{search.strip()}%"] * 3)
    if role.strip():
        clauses.append("lower(u.role) = lower(?)")
        values.append(role.strip())
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        rows = db.execute(
            f"""
            SELECT p.id, p.content, p.created_at, p.removed_at,
                   u.id AS author_id, u.name AS author_name, u.email AS author_email,
                   u.role AS author_role,
                   CASE WHEN lower(u.role) = 'farmer'
                        THEN 'Farmer post' ELSE 'Community post' END AS post_type,
                   CASE WHEN p.removed_at IS NULL
                        THEN 'Active' ELSE 'Removed' END AS status,
                   (SELECT COUNT(*) FROM community_comments c
                    WHERE c.post_id = p.id AND c.removed_at IS NULL) AS comments_count
            FROM community_posts p JOIN users u ON u.id = p.author_id
            {where} ORDER BY p.created_at DESC
            """,
            values,
        ).fetchall()
    items = [{**dict(row), "images": []} for row in rows]
    return {"items": items, "total": len(items)}


@router.get("/api/admin/community/farmers")
async def list_community_farmers(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    page: int = 1,
    page_size: int = 25,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    clauses: list[str] = []
    values: list[Any] = []
    if search.strip():
        term = f"%{search.strip()}%"
        clauses.append(
            "(f.name LIKE ? OR u.name LIKE ? OR u.email LIKE ? OR f.location LIKE ? "
            "OR f.skills_json LIKE ? OR f.services_json LIKE ?)"
        )
        values.extend([term, term, term, term, term, term])
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        total = db.execute(
            f"""
            SELECT COUNT(*) FROM farmer_profiles f
            JOIN users u ON u.id = f.owner_id{where}
            """,
            values,
        ).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT f.farmer_id AS id,
                   COALESCE(NULLIF(f.name, ''), u.name) AS name,
                   f.skills_json, f.services_json, f.experience_years,
                   f.location, f.availability, f.description, f.profile_image,
                   f.phone, f.whatsapp, f.address, f.synced_at,
                   u.id AS user_id, u.email, u.status AS user_status
            FROM farmer_profiles f
            JOIN users u ON u.id = f.owner_id{where}
            ORDER BY f.synced_at DESC LIMIT ? OFFSET ?
            """,
            [*values, page_size, (page - 1) * page_size],
        ).fetchall()
    items = []
    for row in rows:
        item = dict(row)
        item["skills"] = json.loads(item.pop("skills_json"))
        item["services"] = json.loads(item.pop("services_json"))
        item["availability"] = bool(item["availability"])
        items.append(item)
    return {
        "items": items,
        "total": total,
        "page": page,
        "page_size": page_size,
    }


@router.delete("/api/admin/community/posts/{post_id}")
async def remove_community_post(
    post_id: str,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, bool]:
    with _connect() as db:
        result = db.execute(
            "UPDATE community_posts SET removed_at = ? "
            "WHERE id = ? AND removed_at IS NULL",
            (_now(), post_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Community post not found.")
    _admin_action(admin["subject"], "community_post_removed", "community_post", post_id)
    return {"removed": True}


@router.get("/api/admin/community/comments")
async def list_community_comments(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    include_removed: bool = False,
) -> dict[str, Any]:
    clauses: list[str] = []
    values: list[Any] = []
    if not include_removed:
        clauses.append("c.removed_at IS NULL")
    if search.strip():
        clauses.append("(c.content LIKE ? OR u.name LIKE ? OR u.email LIKE ?)")
        values.extend([f"%{search.strip()}%"] * 3)
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        rows = db.execute(
            f"""
            SELECT c.id, c.post_id, c.content, c.created_at, c.removed_at,
                   u.id AS author_id, u.name AS author_name, u.email AS author_email
            FROM community_comments c JOIN users u ON u.id = c.author_id
            {where} ORDER BY c.created_at DESC
            """,
            values,
        ).fetchall()
    return {"items": [dict(row) for row in rows], "total": len(rows)}


@router.delete("/api/admin/community/comments/{comment_id}")
async def remove_community_comment(
    comment_id: str,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, bool]:
    with _connect() as db:
        result = db.execute(
            "UPDATE community_comments SET removed_at = ? "
            "WHERE id = ? AND removed_at IS NULL",
            (_now(), comment_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Community comment not found.")
    _admin_action(
        admin["subject"], "community_comment_removed", "community_comment", comment_id
    )
    return {"removed": True}


@router.post("/api/mobile/feedback")
async def create_mobile_feedback(
    payload: FeedbackCreate,
    authorization: Annotated[str | None, Header()] = None,
) -> dict[str, str]:
    user = _user(authorization)
    title = payload.title.strip()
    message = payload.message.strip()
    if not title or not message:
        raise HTTPException(
            status_code=422,
            detail="Feedback title and message cannot be blank.",
        )
    image_data = payload.image_data
    if image_data:
        header, separator, encoded_image = image_data.partition(",")
        if not separator or header not in {
            "data:image/jpeg;base64",
            "data:image/png;base64",
            "data:image/webp;base64",
        }:
            raise HTTPException(
                status_code=422,
                detail="Feedback image must be JPEG, PNG, or WebP.",
            )
        try:
            decoded_image = base64.b64decode(encoded_image, validate=True)
        except (binascii.Error, ValueError) as error:
            raise HTTPException(
                status_code=422,
                detail="Feedback image data is invalid.",
            ) from error
        if len(decoded_image) > 2 * 1024 * 1024:
            raise HTTPException(
                status_code=413,
                detail="Feedback images must be 2 MB or smaller.",
            )
        image_data = f"{header},{base64.b64encode(decoded_image).decode('ascii')}"

    feedback_id = secrets.token_urlsafe(18)
    created_at = _now()
    with _connect() as db:
        db.execute(
            """
            INSERT INTO feedback(id, user_id, rating, title, message, image_data, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            (
                feedback_id,
                user["subject"],
                payload.rating,
                title,
                message,
                image_data,
                created_at,
            ),
        )
    return {"id": feedback_id, "status": "Pending", "created_at": created_at}


@router.get("/api/admin/feedback")
async def list_feedback(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    status: str = "",
    page: int = 1,
    page_size: int = 25,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    clauses: list[str] = []
    values: list[Any] = []
    if search.strip():
        term = f"%{search.strip()}%"
        clauses.append(
            "(f.title LIKE ? OR f.message LIKE ? OR u.name LIKE ? OR u.email LIKE ?)"
        )
        values.extend([term, term, term, term])
    if status in {"Pending", "Reviewed", "Resolved"}:
        clauses.append("f.status = ?")
        values.append(status)
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        total = db.execute(
            f"""
            SELECT COUNT(*) FROM feedback f
            JOIN users u ON u.id = f.user_id{where}
            """,
            values,
        ).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT f.id, f.rating, f.title, f.message, f.status, f.created_at,
                   (f.image_data IS NOT NULL) AS has_image,
                   u.id AS user_id, u.name AS user_name, u.email
            FROM feedback f
            JOIN users u ON u.id = f.user_id{where}
            ORDER BY f.created_at DESC LIMIT ? OFFSET ?
            """,
            [*values, page_size, (page - 1) * page_size],
        ).fetchall()
    return {
        "items": [dict(row) for row in rows],
        "total": total,
        "page": page,
        "page_size": page_size,
    }


@router.get("/api/admin/feedback/{feedback_id}/image")
async def feedback_image(
    feedback_id: str,
    _: Annotated[sqlite3.Row, Depends(_admin)],
) -> Response:
    with _connect() as db:
        row = db.execute(
            "SELECT image_data FROM feedback WHERE id = ?", (feedback_id,)
        ).fetchone()
    if row is None or not row["image_data"]:
        raise HTTPException(status_code=404, detail="Feedback image not found.")
    header, separator, encoded_image = row["image_data"].partition(",")
    if not separator or header not in {
        "data:image/jpeg;base64",
        "data:image/png;base64",
        "data:image/webp;base64",
    }:
        raise HTTPException(status_code=500, detail="Stored feedback image is invalid.")
    image_type = header.removeprefix("data:").removesuffix(";base64")
    try:
        image = base64.b64decode(encoded_image, validate=True)
    except (binascii.Error, ValueError) as error:
        raise HTTPException(
            status_code=500,
            detail="Stored feedback image is invalid.",
        ) from error
    return Response(content=image, media_type=image_type)


@router.put("/api/admin/feedback/{feedback_id}/status")
async def update_feedback_status(
    feedback_id: str,
    payload: FeedbackStatusUpdate,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, str]:
    with _connect() as db:
        result = db.execute(
            "UPDATE feedback SET status = ? WHERE id = ?",
            (payload.status, feedback_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Feedback not found.")
    _admin_action(
        admin["subject"],
        f"feedback_{payload.status.lower()}",
        "feedback",
        feedback_id,
    )
    return {"id": feedback_id, "status": payload.status}


@router.delete("/api/admin/feedback/{feedback_id}")
async def delete_feedback(
    feedback_id: str,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, bool]:
    with _connect() as db:
        result = db.execute("DELETE FROM feedback WHERE id = ?", (feedback_id,))
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Feedback not found.")
    _admin_action(admin["subject"], "feedback_deleted", "feedback", feedback_id)
    return {"deleted": True}


@router.get("/api/admin/listings")
async def list_listings(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
    status: str = "",
    page: int = 1,
    page_size: int = 25,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    clauses: list[str] = []
    values: list[Any] = []
    if search.strip():
        clauses.append("(l.title LIKE ? OR l.location LIKE ? OR u.name LIKE ? OR u.email LIKE ?)")
        values.extend([f"%{search.strip()}%"] * 4)
    if status == "hidden":
        clauses.append("l.hidden = 1")
    elif status == "visible":
        clauses.append("l.hidden = 0")
    where = f" WHERE {' AND '.join(clauses)}" if clauses else ""
    with _connect() as db:
        total = db.execute(
            f"SELECT COUNT(*) FROM listings l JOIN users u ON u.id = l.owner_id{where}",
            values,
        ).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT l.id, l.title, l.description, l.images_json, l.location, l.acreage,
                   l.soil_type, l.water_source, l.preferred_crop, l.listing_status,
                   l.created_at, l.hidden, l.moderation_note, u.id AS owner_id,
                   u.name AS owner_name, u.email AS owner_email, u.phone AS owner_phone,
                   u.whatsapp_number AS owner_whatsapp, u.address AS owner_address
            FROM listings l JOIN users u ON u.id = l.owner_id{where}
            ORDER BY l.created_at DESC LIMIT ? OFFSET ?
            """,
            [*values, page_size, (page - 1) * page_size],
        ).fetchall()
    items = []
    for row in rows:
        item = dict(row)
        item["images"] = json.loads(item.pop("images_json"))
        item["hidden"] = bool(item["hidden"])
        items.append(item)
    return {"items": items, "total": total, "page": page, "page_size": page_size}


@router.post("/api/admin/listings/{listing_id}/moderation")
async def moderate_listing(
    listing_id: str,
    payload: dict[str, str],
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, Any]:
    hidden = payload.get("action")
    if hidden not in {"hide", "restore"}:
        raise HTTPException(status_code=422, detail="Action must be hide or restore.")
    note = payload.get("note", "").strip()[:500]
    with _connect() as db:
        result = db.execute(
            "UPDATE listings SET hidden = ?, moderation_note = ? WHERE id = ?",
            (1 if hidden == "hide" else 0, note if hidden == "hide" else "", listing_id),
        )
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Listing not found.")
    _admin_action(admin["subject"], f"listing_{hidden}", "listing", listing_id)
    return {"id": listing_id, "hidden": hidden == "hide"}


@router.get("/api/admin/plants")
async def plant_catalog(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
) -> dict[str, Any]:
    path = REPOSITORY_DIR / "dataset for plant recommendation" / "plants_clean.csv"
    catalog = _catalog(path)
    display_fields = {
        "name",
        "growth",
        "soil",
        "sunlight",
        "care_level",
        "watering_text",
        "fertilization",
    }
    items = [
        {key: value for key, value in row.items() if key in display_fields}
        for row in catalog
    ]
    query = search.casefold().strip()
    if query:
        items = [row for row in items if query in " ".join(row.values()).casefold()]
    return {"available": path.exists(), "count": len(catalog), "items": items}


@router.get("/api/admin/crops-trees")
async def crop_tree_catalog(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    search: str = "",
) -> dict[str, Any]:
    crop_path = BACKEND_DIR / "dataset" / "processed_crop_dataset.csv"
    tree_path = REPOSITORY_DIR / "dataset for tree recommendation" / "trees.csv"
    crops = _crop_categories(crop_path)
    trees = _catalog(tree_path)
    query = search.casefold().strip()
    if query:
        crops = [
            row for row in crops
            if query in " ".join(map(str, row.values())).casefold()
        ]
        trees = [row for row in trees if query in " ".join(row.values()).casefold()]
    with _connect() as db:
        managed_rows = db.execute(
            "SELECT id, kind, name, data_json FROM managed_recommendations "
            "ORDER BY kind, name"
        ).fetchall()
    managed = []
    for row in managed_rows:
        item = {
            "id": row["id"],
            "name": row["name"],
            **json.loads(row["data_json"]),
            "managed": True,
        }
        managed.append((row["kind"], item))
    for kind, item in managed:
        if query and query not in json.dumps(item).casefold():
            continue
        (crops if kind == "crop" else trees).append(item)
    return {
        "crop_available": crop_path.exists(),
        "tree_available": tree_path.exists(),
        "crops": crops,
        "trees": trees,
    }


@router.post("/api/admin/managed-recommendations")
async def create_managed_recommendation(
    payload: ManagedRecommendation,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, Any]:
    name = payload.name.strip()
    if not name:
        raise HTTPException(status_code=422, detail="A recommendation name is required.")
    item_id = secrets.token_urlsafe(15)
    now = _now()
    with _connect() as db:
        try:
            db.execute(
                """
                INSERT INTO managed_recommendations(
                    id, kind, name, data_json, created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?)
                """,
                (item_id, payload.kind, name, json.dumps(payload.data), now, now),
            )
        except sqlite3.IntegrityError as exc:
            raise HTTPException(
                status_code=409, detail="A recommendation with this name already exists."
            ) from exc
    _admin_action(admin["subject"], f"{payload.kind}_created", payload.kind, item_id)
    return {"id": item_id, "kind": payload.kind, "name": name, "data": payload.data}


@router.put("/api/admin/managed-recommendations/{item_id}")
async def update_managed_recommendation(
    item_id: str,
    payload: ManagedRecommendation,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, Any]:
    with _connect() as db:
        try:
            result = db.execute(
                """
                UPDATE managed_recommendations
                SET kind = ?, name = ?, data_json = ?, updated_at = ?
                WHERE id = ?
                """,
                (
                    payload.kind, payload.name.strip(), json.dumps(payload.data),
                    _now(), item_id,
                ),
            )
        except sqlite3.IntegrityError as exc:
            raise HTTPException(
                status_code=409, detail="A recommendation with this name already exists."
            ) from exc
        if result.rowcount == 0:
            raise HTTPException(status_code=404, detail="Recommendation not found.")
    _admin_action(admin["subject"], f"{payload.kind}_updated", payload.kind, item_id)
    return {"id": item_id, "kind": payload.kind, "name": payload.name.strip()}


@router.delete("/api/admin/managed-recommendations/{item_id}")
async def delete_managed_recommendation(
    item_id: str,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, bool]:
    with _connect() as db:
        row = db.execute(
            "SELECT kind FROM managed_recommendations WHERE id = ?", (item_id,)
        ).fetchone()
        if row is None:
            raise HTTPException(status_code=404, detail="Recommendation not found.")
        db.execute("DELETE FROM managed_recommendations WHERE id = ?", (item_id,))
    _admin_action(
        admin["subject"], f"{row['kind']}_deleted", row["kind"], item_id
    )
    return {"deleted": True}


@router.get("/api/admin/settings")
async def get_platform_settings(
    _: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, Any]:
    defaults: dict[str, Any] = {
        "platform_name": "BhagBani",
        "contact_email": "",
        "contact_phone": "",
        "logo_url": "",
        "banner_url": "",
        "maintenance_mode": False,
    }
    with _connect() as db:
        rows = db.execute("SELECT key, value FROM platform_settings").fetchall()
    for row in rows:
        defaults[row["key"]] = (
            row["value"] == "true"
            if row["key"] == "maintenance_mode"
            else row["value"]
        )
    return defaults


@router.put("/api/admin/settings")
async def update_platform_settings(
    payload: PlatformSettingsUpdate,
    admin: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, Any]:
    values = payload.model_dump()
    if values["contact_email"] and "@" not in values["contact_email"]:
        raise HTTPException(status_code=422, detail="Enter a valid contact email.")
    with _connect() as db:
        for key, value in values.items():
            stored = "true" if value is True else "false" if value is False else value.strip()
            db.execute(
                """
                INSERT INTO platform_settings(key, value, updated_at)
                VALUES (?, ?, ?)
                ON CONFLICT(key) DO UPDATE SET value = excluded.value,
                    updated_at = excluded.updated_at
                """,
                (key, stored, _now()),
            )
    _admin_action(admin["subject"], "platform_settings_updated", "platform", "settings")
    return values


@router.get("/api/admin/service-status")
async def recommendation_service_status(
    request: Request,
    _: Annotated[sqlite3.Row, Depends(_admin)],
) -> dict[str, str]:
    tree_path = REPOSITORY_DIR / "dataset for tree recommendation" / "trees.csv"
    return {
        "crop_recommendation": (
            "available"
            if hasattr(request.app.state, "recommender")
            else "unavailable"
        ),
        "tree_catalog": "available" if tree_path.exists() else "unavailable",
    }


@router.get("/api/admin/reports")
async def report_data(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    start_date: str | None = None,
    end_date: str | None = None,
) -> dict[str, Any]:
    params: list[Any] = []
    where = " WHERE deleted_at IS NULL" + _date_filter(start_date, "registered_at", params)
    where += _date_filter(end_date, "registered_at", params, after=False)
    with _connect() as db:
        total = db.execute(f"SELECT COUNT(*) FROM users{where}", params).fetchone()[0]
        roles = db.execute(
            f"SELECT role, COUNT(*) AS count FROM users{where} GROUP BY role",
            params,
        ).fetchall()
        farmer_total = (
            db.execute(
                "SELECT COUNT(DISTINCT owner_id) FROM farmer_profiles"
            ).fetchone()[0]
            if not start_date and not end_date
            else None
        )
        growth = db.execute(
            f"SELECT substr(registered_at, 1, 10) AS day, COUNT(*) AS count "
            f"FROM users{where} GROUP BY day ORDER BY day",
            params,
        ).fetchall()
        listing_params: list[Any] = []
        listing_where = " WHERE 1=1" + _date_filter(start_date, "created_at", listing_params)
        listing_where += _date_filter(end_date, "created_at", listing_params, after=False)
        listing_stats = db.execute(
            f"""
            SELECT COUNT(*) AS total,
                   COALESCE(SUM(CASE WHEN hidden = 0 THEN 1 ELSE 0 END), 0) AS visible,
                   COALESCE(SUM(CASE WHEN hidden = 1 THEN 1 ELSE 0 END), 0) AS hidden
            FROM listings{listing_where}
            """,
            listing_params,
        ).fetchone()
        listing_activity = db.execute(
            f"SELECT substr(created_at, 1, 10) AS day, COUNT(*) AS count "
            f"FROM listings{listing_where} GROUP BY day ORDER BY day",
            listing_params,
        ).fetchall()
        summary: dict[str, int] = {}
        for label, table, date_field in (
            ("nurseries", "nurseries", "created_at"),
            ("plants", "nursery_plants", "created_at"),
            ("pickup_orders", "plant_orders", "created_at"),
            ("community", "community_posts", "created_at"),
            ("lands", "listings", "created_at"),
        ):
            category_params: list[Any] = []
            category_where = " WHERE 1=1" + _date_filter(
                start_date, date_field, category_params
            )
            category_where += _date_filter(
                end_date, date_field, category_params, after=False
            )
            summary[label] = db.execute(
                f"SELECT COUNT(*) FROM {table}{category_where}",
                category_params,
            ).fetchone()[0]
    role_counts = {row["role"].lower(): row["count"] for row in roles}
    return {
        "registrations": total,
        "farmers": farmer_total,
        "gardeners": role_counts.get("gardener"),
        "landowners": role_counts.get("landowner"),
        "roles": [dict(row) for row in roles],
        "growth": [dict(row) for row in growth],
        "listings": dict(listing_stats),
        "listing_activity": [dict(row) for row in listing_activity],
        "summary": summary,
    }


@router.get("/api/admin/audit-logs")
async def audit_logs(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    page: int = 1,
    page_size: int = 50,
) -> dict[str, Any]:
    page = max(page, 1)
    page_size = min(max(page_size, 1), 100)
    with _connect() as db:
        total = db.execute("SELECT COUNT(*) FROM audit_logs").fetchone()[0]
        rows = db.execute(
            "SELECT id, admin_id, action, target_type, target_id, created_at "
            "FROM audit_logs ORDER BY created_at DESC LIMIT ? OFFSET ?",
            (page_size, (page - 1) * page_size),
        ).fetchall()
    return {"items": [dict(row) for row in rows], "total": total}


@router.get("/api/admin/export.csv")
async def export_csv(
    _: Annotated[sqlite3.Row, Depends(_admin)],
    report: str = "users",
    start_date: str | None = None,
    end_date: str | None = None,
) -> StreamingResponse:
    if report not in {"users", "listings"}:
        raise HTTPException(status_code=422, detail="Unsupported report.")
    field = "registered_at" if report == "users" else "created_at"
    params: list[Any] = []
    where = " WHERE 1=1" + _date_filter(start_date, field, params)
    where += _date_filter(end_date, field, params, after=False)
    with _connect() as db:
        if report == "users":
            rows = db.execute(
                f"SELECT id, name, email, role, phone, location, registered_at, status "
                f"FROM users{where} ORDER BY registered_at DESC",
                params,
            ).fetchall()
        else:
            rows = db.execute(
                f"""
                SELECT l.id, l.title, l.location, l.acreage, l.listing_status,
                       l.hidden, l.created_at, u.name AS owner_name, u.email AS owner_email
                FROM listings l JOIN users u ON u.id = l.owner_id{where}
                ORDER BY l.created_at DESC
                """,
                params,
            ).fetchall()
    buffer = io.StringIO()
    writer = csv.DictWriter(buffer, fieldnames=list(rows[0].keys()) if rows else ["message"])
    writer.writeheader()
    if rows:
        writer.writerows(
            {
                key: _safe_csv_value(value)
                for key, value in dict(row).items()
            }
            for row in rows
        )
    else:
        writer.writerow({"message": "No records for the selected date range."})
    return StreamingResponse(
        iter([buffer.getvalue()]),
        media_type="text/csv",
        headers={"Content-Disposition": f'attachment; filename="baghbani-{report}.csv"'},
    )


@router.get("/api/admin/export")
async def export_report(
    admin: Annotated[sqlite3.Row, Depends(_admin)],
    report: str = "users",
    format: str = "csv",
    start_date: str | None = None,
    end_date: str | None = None,
) -> Response:
    report_fields = {
        "users": ("registered_at", """
            SELECT id, name, email, role, phone, location, registered_at, status
            FROM users WHERE deleted_at IS NULL
        """),
        "nurseries": ("created_at", """
            SELECT n.id, n.nursery_name, n.owner_name, u.email AS owner_email,
                   n.phone, n.address, n.city, n.approval_status, n.created_at
            FROM nurseries n JOIN users u ON u.id = n.owner_id
        """),
        "plants": ("p.created_at", """
            SELECT p.id, p.name, p.scientific_name, p.category, p.price,
                   p.quantity, p.availability, p.removed_at, n.nursery_name,
                   p.created_at
            FROM nursery_plants p JOIN nurseries n ON n.id = p.nursery_id
        """),
        "pickup_orders": ("created_at", """
            SELECT id, buyer_name, buyer_phone, nursery_name, plant_name,
                   quantity, total_price, payment_method, status, pickup_address,
                   created_at FROM plant_orders
        """),
        "community": ("p.created_at", """
            SELECT p.id, u.name AS author_name, u.email AS author_email,
                   p.content, p.created_at, p.removed_at
            FROM community_posts p JOIN users u ON u.id = p.author_id
        """),
        "lands": ("l.created_at", """
            SELECT l.id, l.title, l.location, l.acreage, l.listing_status,
                   l.hidden, l.created_at, u.name AS owner_name,
                   u.email AS owner_email
            FROM listings l JOIN users u ON u.id = l.owner_id
        """),
    }
    if report not in report_fields:
        raise HTTPException(status_code=422, detail="Unsupported report.")
    if format not in {"csv", "xlsx", "pdf"}:
        raise HTTPException(status_code=422, detail="Format must be csv, xlsx, or pdf.")
    field, query = report_fields[report]
    params: list[Any] = []
    where = " WHERE 1=1" if " WHERE " not in query else ""
    where += _date_filter(start_date, field, params)
    where += _date_filter(end_date, field, params, after=False)
    query = query.rstrip() + where + f" ORDER BY {field} DESC"
    with _connect() as db:
        rows = [dict(row) for row in db.execute(query, params).fetchall()]
        db.execute(
            "INSERT INTO report_exports(admin_id, report_type, format, created_at) "
            "VALUES (?, ?, ?, ?)",
            (admin["subject"], report, format, _now()),
        )
    _admin_action(admin["subject"], "report_exported", "report", report)
    filename = f"baghbani-{report}.{format}"
    if format == "csv":
        buffer = io.StringIO()
        fields = list(rows[0]) if rows else ["message"]
        writer = csv.DictWriter(buffer, fieldnames=fields)
        writer.writeheader()
        if rows:
            writer.writerows(
                {key: _safe_csv_value(value) for key, value in row.items()}
                for row in rows
            )
        else:
            writer.writerow({"message": "No records for the selected date range."})
        return Response(
            buffer.getvalue(),
            media_type="text/csv",
            headers={"Content-Disposition": f'attachment; filename="{filename}"'},
        )
    if format == "xlsx":
        from openpyxl import Workbook

        workbook = Workbook()
        sheet = workbook.active
        sheet.title = report[:31]
        fields = list(rows[0]) if rows else ["message"]
        sheet.append(fields)
        if rows:
            for row in rows:
                sheet.append(
                    [
                        _safe_csv_value(row[field]) if isinstance(row[field], str) else row[field]
                        for field in fields
                    ]
                )
        else:
            sheet.append(["No records for the selected date range."])
        stream = io.BytesIO()
        workbook.save(stream)
        return Response(
            stream.getvalue(),
            media_type="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            headers={"Content-Disposition": f'attachment; filename="{filename}"'},
        )
    return Response(
        _simple_pdf(report, rows),
        media_type="application/pdf",
        headers={"Content-Disposition": f'attachment; filename="{filename}"'},
    )


def _simple_pdf(report: str, rows: list[dict[str, Any]]) -> bytes:
    lines = [f"BhagBani {report.replace('_', ' ').title()} Report"]
    lines.extend(
        " | ".join(f"{key}: {value}" for key, value in row.items())
        for row in rows[:45]
    )
    if not rows:
        lines.append("No records for the selected date range.")
    commands = ["BT", "/F1 8 Tf", "40 790 Td"]
    for index, line in enumerate(lines):
        if index:
            commands.append("0 -16 Td")
        safe_line = line.encode("latin-1", "replace").decode("latin-1")
        safe_line = safe_line.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")
        commands.append(f"({safe_line[:180]}) Tj")
    commands.append("ET")
    content = "\n".join(commands).encode("latin-1")
    objects = [
        b"<< /Type /Catalog /Pages 2 0 R >>",
        b"<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
        b"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 842] "
        b"/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
        b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        b"<< /Length " + str(len(content)).encode() + b" >>\nstream\n"
        + content + b"\nendstream",
    ]
    document = bytearray(b"%PDF-1.4\n")
    offsets = [0]
    for index, obj in enumerate(objects, start=1):
        offsets.append(len(document))
        document.extend(f"{index} 0 obj\n".encode())
        document.extend(obj)
        document.extend(b"\nendobj\n")
    xref_offset = len(document)
    document.extend(f"xref\n0 {len(offsets)}\n".encode())
    document.extend(b"0000000000 65535 f \n")
    for offset in offsets[1:]:
        document.extend(f"{offset:010d} 00000 n \n".encode())
    document.extend(
        f"trailer\n<< /Size {len(offsets)} /Root 1 0 R >>\n"
        f"startxref\n{xref_offset}\n%%EOF".encode()
    )
    return bytes(document)

