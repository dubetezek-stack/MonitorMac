# MacClusterIA

Um agente de programação no Antigravity e no VS Code, com a IA que roda nos seus próprios Macs. Só a busca na internet, quando ligada, sai deles.

1. Escreva a primeira mensagem: o modelo liga sozinho e responde (o MonitorMac abre se estiver fechado). Para escolher outro, clique no nome do modelo, dentro da caixa de mensagem. A lista começa pelos cinco mais usados, com os outros logo abaixo, e mostra a quantização e quantos GB vão para cada Mac. Para programar, use conversa máxima **média** ou **longa**.
2. No editor, abra a pasta do projeto e clique no ícone do MacClusterIA. A barra lateral mostra as conversas; **Conversa nova** abre um chat em uma aba do editor. `Cmd+Option+M` volta para a última.

## O que ele faz

- Lista pastas, lê arquivos, procura textos e vê os erros que o editor aponta.
- Cria e edita arquivos, mostrando a diferença em verde e vermelho. **Desfazer** volta tudo o que a tarefa mudou.
- Roda comandos, como os testes, e usa o resultado para continuar.
- `@arquivo` junta um arquivo ou uma pasta à pergunta. O arquivo aberto e o trecho selecionado também podem ir.
- Recebe arquivos de fora do projeto: PDF, Word, Excel, PowerPoint, imagem e texto. Use o botão `+`, cole, ou arraste segurando `Shift`. Tudo é lido neste Mac. De uma imagem ele lê só o texto; não enxerga a foto.
- Busca na internet e lê páginas e PDFs públicos quando precisa, pelo DuckDuckGo. Desligue no botão `+`. Pede o MonitorMac 2.4.0.
- Consulta o MonitorMac: uso, temperatura, memória, programas abertos, Macs do cluster, tarefas e as conversas do IA Chat. Só lê. Pede o MonitorMac 2.4.0.
- Trabalha em mais de uma conversa ao mesmo tempo, cada uma na sua aba. A bolinha na lista mostra quem está trabalhando (azul) e quem espera a sua autorização (laranja). Fechar a aba não para a tarefa. Duas respostas juntas dividem a velocidade do modelo.
- Lê as outras conversas de IA deste Mac, abertas e antigas: MacClusterIA, Claude Code, agente do Antigravity e IA Chat. Basta pedir ("veja o que combinei no Claude"), ou juntar uma pela barra lateral, em **Outros chats**. Só lê o que foi dito, esconde senhas e chaves de formato conhecido, e dá para desligar no botão `+`.
- Segue as instruções de `AGENTS.md` ou `CLAUDE.md`, se o projeto tiver.
- Guarda as conversas de cada projeto só neste Mac.

## Esforço

No botão do modelo, o controle **Esforço** define quanto o modelo pensa antes de responder. Só aparecem os níveis que o modelo ligado aceita:

| Modelo | Níveis |
|---|---|
| Qwen4 35B | Direto, Baixo, Alto, Máximo |
| gpt-oss | Baixo, Médio, Alto |
| Qwen3 | Direto, Pensar |
| Qwen2.5 Coder | não tem; o controle some |

## Macs e ajustes

- **Macs**, no botão ao lado do modelo: quem está no ar, a ligação, a temperatura, a memória livre e quanto do modelo está em cada um. Em **Automático**, o modelo usa o mínimo de Macs, que é o mais rápido. Em **Escolher**, você marca quais entram, até todos. Escolher pede o MonitorMac 2.4.0.
- **Ajustes**, no botão da caixa de mensagem: atualizar sozinho pelo GitHub, procurar versão agora e quando ligar o modelo sozinho (ao enviar, ao abrir a conversa ou nunca).

Se a conexão entre os Macs cair no meio de uma resposta, a extensão espera o cluster se refazer e pede de novo.

## Modos (`Shift+Tab`)

| Modo | Editar arquivos | Rodar comandos |
|---|---|---|
| Perguntar | pergunta | pergunta |
| Editar sozinho | não pergunta | pergunta |
| Full | não pergunta | não pergunta |
| Só planejar | não edita | não roda |

O **Full** pede uma confirmação na primeira vez em cada projeto e fica fora do `Shift+Tab`, para ninguém entrar nele sem querer. Mesmo nele, os comandos mais óbvios de apagar o disco ou a sua pasta pessoal inteira ainda perguntam. **Desfazer** volta os arquivos editados, mas não o que um comando fez.

## Segurança

- Só mexe dentro da pasta aberta no editor e nunca na pasta `.git`.
- Arquivos que podem fazer o editor rodar programas, como os de `.vscode`, pedem autorização em todos os modos, menos no Full.
- Em pasta que você não marcou como confiável, só lê.
- Um comando autorizado roda com as mesmas permissões que você tem no Terminal. Confira antes de clicar em **Rodar**.

Para instalar: Extensões, menu `…`, **Instalar do VSIX**, e escolha o arquivo `MacClusterIA-2.10.0.vsix`. Depois disso ela se atualiza sozinha pelos releases do GitHub. Para cuidar disso à mão, desligue **Atualizar sozinho pelo GitHub** em Ajustes.
