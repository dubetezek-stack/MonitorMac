"""Abre o motor da Meta (muse-inference) só para o MonitorMac.

Exige a chave, diz se está ocupado, aceita os pedidos do mesmo jeito que os outros motores
e solta a memória se o app sumir. Uso: servidor.py modelo.pte porta contexto conversas
"""

import hashlib
import hmac
import json
import os
import socket
import sys
import threading
import time
from pathlib import Path

KEY = os.environ.pop("MM_KEY", "")
LIMIT = 64 * 1024 * 1024
EFFORTS = ("low", "medium", "high", "xhigh")
# Só isto passa: o motor recusa o que não conhece, e outros campos não são deste app.
FIELDS = ("messages", "tools", "tool_choice", "stream", "stream_options", "max_tokens", "max_completion_tokens", "temperature", "top_p", "top_k", "seed", "stop")


def conversation(messages):
    """Uma marca que não muda enquanto a conversa cresce: o motor guarda o que já leu dela e continua dali."""
    start = []
    for m in messages:
        start.append([m.get("role"), m.get("content")])
        if m.get("role") == "user":
            break
    return "c-" + hashlib.sha256(json.dumps(start, sort_keys=True).encode()).hexdigest()[:32]


def tidy(body):
    """O pedido no formato que o motor aceita."""
    out = {k: body[k] for k in FIELDS if body.get(k) is not None}
    given = body.get("chat_template_kwargs")
    effort = body.get("reasoning_effort") or (given.get("reasoning_effort") if isinstance(given, dict) else None)
    # o Muse sempre pensa: "sem pensar" vira o mínimo
    out["reasoning_effort"] = effort if effort in EFFORTS else "low"
    if isinstance(out.get("messages"), list) and all(isinstance(m, dict) for m in out["messages"]):
        out["session_id"] = conversation(out["messages"])
    return out


class Door:
    """Fica na frente do motor: confere a chave e conta os pedidos."""

    def __init__(self, app):
        self.app, self.busy, self.total = app, 0, 0

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        ask = (scope["method"], scope["path"])
        if ask == ("GET", "/health"):
            return await self.app(scope, receive, send)
        sent = dict(scope["headers"]).get(b"authorization", b"")
        if not KEY or not hmac.compare_digest(sent, f"Bearer {KEY}".encode()):
            return await self.say(send, 401, {"error": {"message": "Chave errada"}})
        if ask == ("GET", "/ocupado"):
            return await self.say(send, 200, {"ocupado": self.busy, "pedidos": self.total})
        if ask == ("GET", "/v1/models"):
            return await self.app(scope, receive, send)
        if ask != ("POST", "/v1/chat/completions"):
            return await self.say(send, 404, {"error": {"message": "Não existe"}})
        data, more = b"", True
        while more:
            m = await receive()
            if m["type"] == "http.disconnect":
                return None
            data += m.get("body", b"")
            more = m.get("more_body", False)
            if len(data) > LIMIT:
                return await self.say(send, 413, {"error": {"message": "Pedido grande demais"}})
        try:
            body = json.loads(data)
            if not isinstance(body, dict):
                raise ValueError
        except ValueError:
            return await self.say(send, 400, {"error": {"message": "Pedido inválido"}})
        data, given = json.dumps(tidy(body)).encode(), False

        async def again():
            nonlocal given
            if given:
                return await receive()  # daqui em diante só interessa se quem pediu saiu
            given = True
            return {"type": "http.request", "body": data, "more_body": False}

        # só o que o motor usa: nenhum cabeçalho de quem pediu escolhe a conversa
        scope = {**scope, "query_string": b"", "headers": [(b"content-type", b"application/json"), (b"content-length", str(len(data)).encode())]}
        self.busy += 1
        self.total += 1
        try:
            await self.app(scope, again, send)
        finally:
            self.busy -= 1

    @staticmethod
    async def say(send, code, what):
        data = json.dumps(what).encode()
        await send({"type": "http.response.start", "status": code, "headers": [(b"content-type", b"application/json"), (b"content-length", str(len(data)).encode())]})
        await send({"type": "http.response.body", "body": data})


def watch(parent):
    """Sem o app, o modelo não fica preso na memória."""
    while os.getppid() == parent:
        time.sleep(2)
    os._exit(0)


def main():
    model, port, context, talks = Path(sys.argv[1]), *map(int, sys.argv[2:5])
    if not KEY:
        sys.exit("error: falta a chave")
    threading.Thread(target=watch, args=(os.getppid(),), daemon=True).start()

    import uvicorn
    from muse_inference import glimmer
    from muse_inference.config import load_settings
    from muse_inference.runtime import QueuedRequests, check_platform

    check_platform()
    extra = json.loads(os.environ.pop("MM_AJUSTES", "{}"))  # só para medir
    settings = load_settings({
        "context": context,
        "default_max_tokens": context,
        "concurrency": talks,
        "prefix_cache_entries": talks,  # sem isto, cada pergunta releria a conversa inteira
        "kv_storage": "q4_gs32_zpf16",  # a conversa em 4 bits: um terço da memória
        # Medido no M5 Pro, código e texto: 23,7 e 20,7 tokens/s com 2, contra 19,7 e 18,2 com 1, 21,3 e 17,5 com 3 e 23,0 e 16,6 com 4.
        "dflash_n_draft": 2,
        **extra,
    })
    with socket.create_server(("127.0.0.1", port)) as door:
        app = glimmer.build_app(model, settings, api_dialect="openai", evict_idle_sessions=True)
        app = Door(QueuedRequests(app, settings.concurrency))  # quem chega com o motor ocupado espera a vez
        uvicorn.Server(uvicorn.Config(app, log_level="warning", timeout_graceful_shutdown=2)).run(sockets=[door])


if __name__ == "__main__":
    main()
