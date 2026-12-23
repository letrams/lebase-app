"""Lebase: вхід у Telegram і список чатів для SET-03e (Telethon). Аппка запускає його як
`uv run --quiet --no-project --with telethon python -I telegram-login.py` (без uv — `python3 -I`, тоді Telethon має стояти).

Протокол — JSON-рядки (формат і розбір — `TelegramHelper` у ZvodCore, `Telegram.swift`):
  stdin  {"cmd": "qr_start" | "phone" | "code" | "resend" | "password" | "use_session" | "status" | "dialogs" | "logout" | "quit", ...}
  stdout {"event": "ready" | "qr" | "code_sent" | "password_needed" | "done" | "authorized" | "unauthorized"
                   | "dialogs" | "logged_out" | "error", ...}

api_id / api_hash — зі змінних TELEGRAM_API_ID / TELEGRAM_API_HASH (аппка бере їх з Keychain). Рядок сесії приходить
лише в stdin (`use_session`) і йде лише в stdout (`done`) — на диск, у stderr і в логи не пишеться.
Лише читання: повідомлень не надсилає, нічого в Telegram не змінює (крім «logout» — завершити цю сесію).
"""
import asyncio
import json
import os
import sys
import threading


def emit(event, **fields):
    fields["event"] = event
    sys.stdout.write(json.dumps(fields, ensure_ascii=False) + "\n")
    sys.stdout.flush()


try:
    from telethon import TelegramClient, errors, functions, utils
    from telethon.sessions import StringSession
    from telethon.tl import types as t
except ImportError:
    emit("error", code="NO_TELETHON", message="telethon не встановлено")
    sys.exit(2)


def error_fields(e):
    """Помилка Telegram → код, який аппка перекладає (`TelegramError`)."""
    if isinstance(e, errors.FloodWaitError):
        return {"code": "FLOOD_WAIT", "seconds": int(getattr(e, "seconds", 0) or 0)}
    if isinstance(e, (errors.AuthKeyUnregisteredError, errors.SessionRevokedError, errors.SessionExpiredError,
                      errors.UserDeactivatedError)):
        return {"code": "SESSION_REVOKED"}
    if isinstance(e, errors.RPCError):
        return {"code": str(getattr(e, "message", "") or type(e).__name__).upper()}
    if isinstance(e, (ConnectionError, OSError, asyncio.TimeoutError)):
        return {"code": "NETWORK"}
    return {"code": "UNKNOWN", "message": type(e).__name__}


def user_fields(me):
    name = " ".join(x for x in [getattr(me, "first_name", None), getattr(me, "last_name", None)] if x)
    return {"id": me.id, "name": name or (me.username or str(me.id)), "username": me.username or ""}


def kind_of(entity):
    if isinstance(entity, t.User):
        return "bot" if entity.bot else "direct"
    if isinstance(entity, t.Channel):
        return "channel" if entity.broadcast else "group"
    return "group"


def title_of(entity):
    if isinstance(entity, t.User):
        return " ".join(x for x in [entity.first_name, entity.last_name] if x) or entity.username or str(entity.id)
    return getattr(entity, "title", None) or str(entity.id)


class Helper:
    def __init__(self, api_id, api_hash):
        self.api_id, self.api_hash = api_id, api_hash
        self.client = None
        self.phone = None
        self.qr_task = None

    async def fresh(self, session=""):
        if self.qr_task:
            self.qr_task.cancel()
            self.qr_task = None
        if self.client:
            await self.client.disconnect()
        self.client = TelegramClient(StringSession(session), self.api_id, self.api_hash,
                                     device_model="Lebase (Mac)", system_version="macOS", app_version="Lebase")
        await self.client.connect()

    async def finish(self):
        me = await self.client.get_me()
        emit("done", session=self.client.session.save(), user=user_fields(me))

    async def password_needed(self):
        hint = ""
        try:
            pw = await self.client(functions.account.GetPasswordRequest())
            hint = pw.hint or ""
        except Exception:
            pass
        emit("password_needed", hint=hint)

    async def qr_loop(self):
        try:
            qr = await self.client.qr_login()
            while True:
                emit("qr", url=qr.url, expires=int(qr.expires.timestamp()))
                try:
                    # Без timeout Telethon чекає до `expires` токена (~30 с), потім TimeoutError → новий токен.
                    await qr.wait()
                    await self.finish()
                    return
                except asyncio.TimeoutError:
                    await qr.recreate()
        except errors.SessionPasswordNeededError:
            await self.password_needed()
        except asyncio.CancelledError:
            raise
        except Exception as e:
            emit("error", **error_fields(e))

    async def handle(self, m):
        cmd = m.get("cmd")
        if cmd == "qr_start":
            await self.fresh()
            self.qr_task = asyncio.ensure_future(self.qr_loop())
        elif cmd == "phone":
            await self.fresh()
            self.phone = str(m.get("phone", "")).strip()
            sent = await self.client.send_code_request(self.phone)
            emit("code_sent", type=sent_type(sent), timeout=int(getattr(sent, "timeout", None) or 0))
        elif cmd == "resend":
            sent = await self.client.send_code_request(self.phone)
            emit("code_sent", type=sent_type(sent), timeout=int(getattr(sent, "timeout", None) or 0))
        elif cmd == "code":
            try:
                await self.client.sign_in(phone=self.phone, code=str(m.get("code", "")).strip())
                await self.finish()
            except errors.SessionPasswordNeededError:
                await self.password_needed()
        elif cmd == "password":
            await self.client.sign_in(password=str(m.get("password", "")))
            await self.finish()
        elif cmd == "use_session":
            await self.fresh(str(m.get("session", "")))
        elif cmd == "status":
            if await self.client.is_user_authorized():
                emit("authorized", user=user_fields(await self.client.get_me()))
            else:
                emit("unauthorized")
        elif cmd == "dialogs":
            await self.dialogs()
        elif cmd == "logout":
            await self.client.log_out()
            emit("logged_out")
        else:
            emit("error", code="BAD_COMMAND", message=str(cmd))

    async def dialogs(self):
        """Чати і папки (chat folders) для вибору; id — як у Bot API (`utils.get_peer_id`), той самий, що в allowlist."""
        folders = []
        try:
            res = await self.client(functions.messages.GetDialogFiltersRequest())
            for f in getattr(res, "filters", res):
                if isinstance(f, t.DialogFilterDefault):
                    continue
                title = getattr(f, "title", None)
                title = getattr(title, "text", title)
                ids = []
                for p in list(getattr(f, "pinned_peers", [])) + list(getattr(f, "include_peers", [])):
                    try:
                        ids.append(utils.get_peer_id(p))
                    except Exception:
                        continue
                folders.append({"title": str(title), "ids": ids})
        except Exception:
            pass
        chats = []
        async for d in self.client.iter_dialogs(limit=500):
            e = d.entity
            chats.append({"id": utils.get_peer_id(e), "title": title_of(e), "kind": kind_of(e)})
        emit("dialogs", chats=chats, folders=folders)


def sent_type(sent):
    name = type(getattr(sent, "type", None)).__name__
    return "app" if "App" in name else "sms" if "Sms" in name else "call" if "Call" in name else "other"


def read_stdin(loop, queue):
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            msg = json.loads(line)
        except ValueError:
            continue
        loop.call_soon_threadsafe(queue.put_nowait, msg)
    loop.call_soon_threadsafe(queue.put_nowait, None)


async def main():
    try:
        api_id = int(os.environ.get("TELEGRAM_API_ID", ""))
        api_hash = os.environ["TELEGRAM_API_HASH"]
    except (ValueError, KeyError):
        emit("error", code="NO_API_ID")
        return
    queue = asyncio.Queue()
    threading.Thread(target=read_stdin, args=(asyncio.get_running_loop(), queue), daemon=True).start()
    h = Helper(api_id, api_hash)
    await h.fresh()
    emit("ready")
    while True:
        m = await queue.get()
        if m is None or m.get("cmd") == "quit":
            break
        try:
            await h.handle(m)
        except Exception as e:
            emit("error", **error_fields(e))
    if h.client:
        await h.client.disconnect()


if __name__ == "__main__":
    asyncio.run(main())
