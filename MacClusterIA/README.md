# MacClusterIA

Um agente de programação no Antigravity e no VS Code, com a IA que roda nos seus próprios Macs, sem internet.

1. Escreva a primeira mensagem: o modelo liga sozinho e responde (o MonitorMac abre se estiver fechado). Para escolher outro, clique no nome do modelo, embaixo da conversa. A lista mostra quantos GB vão para cada Mac. Para programar, use conversa máxima **média** ou **longa**.
2. No editor, abra a pasta do projeto e clique no ícone do MacClusterIA (ou `Cmd+Option+M`). O botão no topo abre a conversa em uma aba.

## O que ele faz

- Lista pastas, lê arquivos, procura textos e vê os erros que o editor aponta.
- Cria e edita arquivos, mostrando a diferença em verde e vermelho. **Desfazer** volta tudo o que a tarefa mudou.
- Roda comandos, como os testes, e usa o resultado para continuar.
- `@arquivo` junta um arquivo ou uma pasta à pergunta. O arquivo aberto e o trecho selecionado também podem ir.
- Recebe arquivos de fora do projeto: PDF, Word, Excel, PowerPoint, imagem e texto. Use o clipe, cole, ou arraste segurando `Shift`. Tudo é lido neste Mac. De uma imagem ele lê só o texto; não enxerga a foto.
- Segue as instruções de `AGENTS.md` ou `CLAUDE.md`, se o projeto tiver.
- Guarda as conversas de cada projeto só neste Mac.

## Esforço

O botão **Esforço** define quanto o modelo pensa antes de responder. Só aparecem os níveis que o modelo ligado aceita:

| Modelo | Níveis |
|---|---|
| Qwen4 35B | Direto, Baixo, Alto, Máximo |
| gpt-oss | Baixo, Médio, Alto |
| Qwen3 | Direto, Pensar |
| Qwen2.5 Coder | não tem; o botão some |

## Macs e ajustes

- **Macs**, no painel do modelo: quem está no ar, a ligação, a temperatura, a memória livre e quanto do modelo está em cada um. Pede o MonitorMac 2.3.0 ou mais novo.
- **Ajustes**, no botão do topo: atualizar sozinho pelo GitHub, procurar versão agora e quando ligar o modelo sozinho (ao enviar, ao abrir a conversa ou nunca).

Se a conexão entre os Macs cair no meio de uma resposta, a extensão espera o cluster se refazer e pede de novo.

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

Para instalar: Extensões, menu `…`, **Instalar do VSIX**, e escolha o arquivo `MacClusterIA-2.2.1.vsix`. Depois disso ela se atualiza sozinha pelos releases do GitHub. Para cuidar disso à mão, desligue **Atualizar sozinho pelo GitHub** em Ajustes.
