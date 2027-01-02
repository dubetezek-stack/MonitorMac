"""Abre um Mac do cluster oMLX. No Mac que responde, exige a chave e fala como os outros motores do MonitorMac."""

import hmac
import io
import json
import os
import sys
import threading

from mlx_lm import server

KEY = os.environ.pop("MM_KEY", "")
CONTEXT = int(os.environ.pop("MM_CONTEXT", "16384"))
LIMIT = 64 * 1024 * 1024
_busy = 0
_total = 0
_lock = threading.Lock()
_post = server.APIHandler.do_POST
_get = server.APIHandler.do_GET
_response = server.APIHandler.generate_response
_headers = server.APIHandler._set_completion_headers


def _defaults():
    """O que o pedido não disser: o jeito de escrever que veio com o modelo, e resposta sem corte curto."""
    out = {"max_tokens": CONTEXT}
    try:
        with open(os.path.join(sys.argv[sys.argv.index("--model") + 1], "generation_config.json")) as f:
            given = json.load(f)
        out.update({k: given[k] for k in ("temperature", "top_p", "top_k", "min_p") if isinstance(given.get(k), (int, float))})
    except (OSError, ValueError, IndexError):
        pass
    return out


DEFAULTS = _defaults()


def _refuse(self, code, text):
    self._set_completion_headers(code)
    self.end_headers()
    self.wfile.write(json.dumps({"error": {"message": text}}).encode())


def _allowed(self):
    sent = self.headers.get("Authorization", "")
    return bool(KEY) and hmac.compare_digest(sent.encode(), f"Bearer {KEY}".encode())


def do_GET(self):
    if self.path == "/health":
        return _get(self)
    if not _allowed(self):
        return _refuse(self, 401, "Chave errada")
    if self.path == "/ocupado":
        self._set_completion_headers(200)
        self.end_headers()
        self.wfile.write(json.dumps({"ocupado": _busy, "pedidos": _total}).encode())
        return None
    return _refuse(self, 404, "Não existe")


def do_POST(self):
    global _busy, _total
    if not _allowed(self):
        return _refuse(self, 401, "Chave errada")
    try:
        size = int(self.headers.get("Content-Length", ""))
        if not 0 < size <= LIMIT:
            raise ValueError
        body = json.loads(self.rfile.read(size))
        if not isinstance(body, dict):
            raise ValueError
    except ValueError:
        return _refuse(self, 400, "Pedido inválido")
    # só existe um modelo aqui: qualquer outro nome faria o servidor tentar abrir mais um
    for name in ("model", "draft_model", "adapters"):
        body.pop(name, None)
    if "max_completion_tokens" in body:
        body["max_tokens"] = body.pop("max_completion_tokens")
    data = json.dumps({**DEFAULTS, **{k: v for k, v in body.items() if v is not None}}).encode()
    del self.headers["Content-Length"]
    self.headers["Content-Length"] = str(len(data))
    source, self.rfile = self.rfile, io.BytesIO(data)
    with _lock:
        _busy += 1
        _total += 1
    try:
        return _post(self)
    finally:
        self.rfile = source
        with _lock:
            _busy -= 1


def set_completion_headers(self, status_code=200):
    # o servidor responde 404 quando o texto não cabe na memória; para o app isso é pedido grande demais
    return _headers(self, 400 if status_code == 404 and self.command == "POST" else status_code)


def generate_response(self, *args, **kwargs):
    out = _response(self, *args, **kwargs)
    for choice in out.get("choices", ()):
        for part in ("delta", "message"):
            part = choice.get(part)
            if isinstance(part, dict) and "reasoning" in part:
                part["reasoning_content"] = part.pop("reasoning")
    return out


server.APIHandler.do_GET = do_GET
server.APIHandler.do_POST = do_POST
server.APIHandler._set_completion_headers = set_completion_headers
server.APIHandler.generate_response = generate_response

from omlx.cluster.inference_worker import main  # noqa: E402

if __name__ == "__main__":
    sys.exit(main())
