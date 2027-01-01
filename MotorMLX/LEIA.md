# oMLX dividido entre dois Macs

O oMLX 0.8.9 (https://github.com/jundot/omlx, licença Apache 2.0) ainda não divide o Qwen4 entre Macs.
O MonitorMac baixa o pacote oficial, confere a assinatura e, numa cópia separada, aplica o que está nesta pasta.
O motor usado em um Mac só continua igual ao original.

- `qwen4_moe_mlx_lm/` e a mudança em `planner.py`: da contribuição aberta jundot/omlx #6881, com o rascunho de palavras (MTP) acrescentado aqui.
- `motor.patch`: liga o acima no motor e corrige o reaproveitamento da conversa com MTP em `telemetry.py`.
- `plano.py`: decide quantas camadas ficam em cada Mac.
- `servidor.py`: abre o motor com chave de acesso.

Os arquivos derivados do oMLX seguem a licença Apache 2.0 e foram modificados.
