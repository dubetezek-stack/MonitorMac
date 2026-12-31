# MacClusterIA

Um agente de programação no Antigravity e no VS Code, com a IA que roda nos seus próprios Macs, sem internet.

1. Clique no nome do modelo, embaixo da conversa, escolha um e ele liga (o MonitorMac abre sozinho). A lista mostra quantos GB vão para cada Mac. Para programar, use conversa máxima **média** ou **longa**.
2. No editor, abra a pasta do projeto e clique no ícone do MacClusterIA (ou `Cmd+Option+M`). O botão no topo abre a conversa em uma aba.

## O que ele faz

- Lista pastas, lê arquivos, procura textos e vê os erros que o editor aponta.
- Cria e edita arquivos, mostrando a diferença em verde e vermelho. **Desfazer** volta tudo o que a tarefa mudou.
- Roda comandos, como os testes, e usa o resultado para continuar.
- `@arquivo` junta um arquivo ou uma pasta à pergunta. O arquivo aberto e o trecho selecionado também podem ir.
- Segue as instruções de `AGENTS.md` ou `CLAUDE.md`, se o projeto tiver.
- Guarda as conversas de cada projeto só neste Mac.

## Modos (`Shift+Tab`)

| Modo | Editar arquivos | Rodar comandos |
|---|---|---|
| Perguntar antes de editar | pergunta | pergunta |
| Editar sozinho | não pergunta | pergunta |
| Só planejar | não edita | não roda |

## Segurança

- Só mexe dentro da pasta aberta no editor e nunca na pasta `.git`.
- Arquivos que podem fazer o editor rodar programas, como os de `.vscode`, sempre pedem autorização.
- Em pasta que você não marcou como confiável, só lê.
- Um comando autorizado roda com as mesmas permissões que você tem no Terminal. Confira antes de clicar em **Rodar**.

Para instalar: Extensões, menu `…`, **Instalar do VSIX**, e escolha o arquivo `MacClusterIA-2.1.0.vsix`. Depois disso ela se atualiza sozinha pelos releases do GitHub. Para cuidar disso à mão, desligue `macclusteria.atualizarSozinho` nos Ajustes.
