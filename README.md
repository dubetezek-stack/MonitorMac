# MonitorMac

Monitor de desempenho nativo para **macOS** (Swift + SwiftUI) inspirado no **Gerenciador de Tarefas do Windows**, feito sob medida para Macs com **Apple Silicon** (também compatível com Intel), em **português (pt-BR)** e **modo escuro**.

## Recursos

- **CPU (Geral e Por Núcleo):** gráficos em tempo real separados por tier de desempenho (ex.: **Super** em âmbar e **Performance** em azul no Apple M5 Pro), além de processos, threads, carga média e tempo ativo.
- **GPU (Motores e Memória):** grade 2×2 com **Uso Total (Device)**, **Renderer (3D / Compute)**, **Tiler (Geometria)** e **Memória GPU (Unificada)**, mais versão do Metal e contagem de núcleos.
  - *Nota técnica:* no Apple Silicon, o macOS não expõe o uso individual por núcleo da GPU para apps; por isso a telemetria é exibida por motor gráfico (como no Windows Task Manager).
- **Memória Unificada:** histórico de 60 segundos + barra de composição (`Apps`, `Sistema / Wired`, `Comprimida`, `Cache` e `Livre`), uso de swap e pressão de memória.
- **Temperatura, Energia, Clocks e Ventoinhas (sem `sudo`):**
  - **Clocks de CPU e GPU (`IOReport` + `pmgr`):** frequências efetivas ao vivo em GHz/MHz para os clusters de CPU (Super e Performance) e GPU (`GPUPH`).
  - **Potência em Watts:** consumo da GPU (`IOReport GPU Energy`), CPU/SoC (`AppleSMC`) e sistema total (`SMC PSTR`).
  - **Temperaturas e Ventoinhas (`AppleSMC`):** gráficos de 60s de CPU e GPU, sensores (`CPU Die`, `GPU Die`, `SoC`, `SSD NAND`, `Bateria`, `Chassi`), estado térmico e rotação em RPM das ventoinhas.
- **Controle Inteligente de Ventoinhas (opcional, estilo Macs Fan Control):**
  - Desativado por padrão na aba **Energia & Temp.** — só pede autorização se você optar por ativar, com suporte a **Touch ID** (via Instalador nativo do macOS com `MonitorMacFanHelper.pkg` e detecção automática) ou senha direta.
  - Modos: **Automático (macOS)**, **Temp. Target**, **Power Target (W)**, **Inteligente (Temp + Power)** e **Manual (RPM fixo)**, além de perfis rápidos (**Silencioso**, **Equilibrado**, **Performance**, **Máximo 100%**) e controle **Sincronizado** ou **Por Ventoinha** (independente para cada fan, ex.: Fan 1 → CPU e Fan 2 → GPU).
  - Proteções integradas: **Watchdog de 15s** (restaura Automático se o app travar/fechar), **Segurança térmica a 94°C** (força 100% RPM) e detecção de conflito se o *Macs Fan Control* estiver aberto.
- **Acesso Remoto na Rede Local (Mac-to-Mac e pronto para iPhone):**
  - Ative **"Acesso Remoto"** no rodapé da barra lateral do Mac A.
  - Descobre automaticamente outros Macs via **Bonjour (`_monitormac._tcp`)** e serve JSON ao vivo em `/api/v1/info` e `/api/v1/telemetry` (com PIN opcional de 6 dígitos).
  - No Mac B, clique no Mac encontrado para abrir uma **janela completa idêntica** mostrando todos os dados do Mac A em tempo real.
- **Cluster MAC: os Macs trabalhando juntos (aba Cluster MAC):**
  - **Cinco tipos de trabalho:** fotos e animações do **Blender** (GPU), conversão de **vídeos** (chip de vídeo), **fotos** em lote para JPEG, HEIC, AVIF ou PNG (CPU), **transcrição** de áudio e vídeo com legenda e **IA em textos** (chip de IA, sem internet). Os dois últimos precisam do macOS 26.
  - **Uma fila para cada parte do Mac:** Blender, vídeos, fotos e transcrição andam ao mesmo tempo. Trabalhos da mesma parte esperam a vez.
  - **Rede automática:** usa o caminho mais rápido que existir, na ordem Thunderbolt, cabo e Wi-Fi. Se um cair, passa para o próximo. *Testar rede* mostra a velocidade real. Mac dormindo: o app tenta acordar pela rede.
  - **Divisão:** cada Mac pega o próximo item quando termina o dele; um Mac lento não pega os últimos se os outros terminariam antes. Se um Mac cair, o item volta para a fila. Dá para pausar, cancelar e retomar depois de fechar o app.
  - **Este Mac:** escolha se os outros podem usar GPU, CPU, chip de vídeo e chip de IA, se só ajuda quando ninguém está usando, e em que temperatura pausa para esfriar.
  - **iPhone:** acompanha, pausa, continua e cancela, na mesma rede. O aviso na hora só chega com o app aberto; com ele fechado, vem um aviso no horário previsto.
  - **Autorização uma vez por aparelho**, com código de 6 números igual nas duas telas. A conexão é cifrada, o iPhone não consegue mandar trabalho e só existem as tarefas da lista, nunca comandos livres.
  - O Blender roda isolado: não usa a rede, não lê a pasta pessoal e só grava na pasta da tarefa. Precisa da mesma versão (ex.: 5.2) em todos os Macs. Texturas vão junto; vídeos, sequências de imagens e simulações externas não.
- **IA Chat e IA Config: modelos de IA abertos nos seus Macs:**
  - **Aba IA Chat:** converse, anexe arquivos de texto ou código, escolha o modelo e veja as conversas antigas. A primeira mensagem já liga o modelo. Mostra os tokens por segundo.
  - **Internet:** o modelo procura (DuckDuckGo) e lê páginas e PDFs públicos quando precisa, e cita o endereço. Só a busca sai dos seus Macs, e dá para desligar no botão Internet. Não abre endereços da sua rede local.
  - **As conversas em todos os aparelhos:** cada Mac e o iPhone autorizado veem as conversas de todos, ao vivo, e continuam qualquer uma. A resposta sai no aparelho onde a conversa começou; se ele estiver fora, ela passa para quem continuou. Comandos de terminal só são autorizados no próprio Mac, a menos que você ligue essa opção em IA Config.
  - **Janela flutuante:** o chat em uma janela pequena, na frente das outras telas. Abre pelo chat ou pela barra de menus.
  - **Escolha dos Macs:** automático (o mínimo, mais rápido) ou todos os que você marcar.
  - **No iPhone e nos outros Macs:** o modelo ligado em um Mac atende o chat de todos os aparelhos autorizados, na mesma rede. Dá para desligar esse compartilhamento.
  - **Usar o Mac:** a IA consulta memória, temperatura e modelo em uso dos Macs. Comandos no terminal só rodam depois do seu clique, um por vez.
  - **Aba IA Config:** junte os Macs, escolha quanta memória cada um dá para a IA (automático ou manual), baixe modelos e ligue os que não cabem em um só.
  - **Baixe e ligue:** procura modelos `.gguf` na Hugging Face, baixa com pausa e retomada e confere se o arquivo chegou igual ao original. Também usa os que você já tem (`~/modelos-llm`, `~/llama.cpp`, LM Studio ou outra pasta).
  - **Cluster:** clique em *Adicionar ao cluster* em cada Mac encontrado na rede. O modelo é dividido só quando não cabe em um Mac. Se um Mac cair, religa sozinho com os que ficaram, se couber.
  - **GB por Mac:** antes de ligar, mostra a previsão do que vai para cada Mac; ligado, o que o motor pegou de verdade.
  - **O que esperar:** juntar Macs soma memória, não velocidade. Divididos, modelos MoE (como o Qwen4 35B-A3B) respondem bem; modelos densos grandes ficam lentos.
  - Extensão **MacClusterIA** para Antigravity e VS Code: um agente que lê o projeto, edita arquivos mostrando a diferença e roda comandos com a sua autorização. Liga e troca o modelo por ela mesma e se atualiza sozinha (pasta `MacClusterIA/`, arquivo `.vsix` nas Releases).
  - **Dois motores:** o llama.cpp abre modelos GGUF, em um Mac ou divididos entre vários. O [oMLX](https://github.com/jundot/omlx) (licença Apache 2.0) abre modelos MLX e é instalado com um clique em **IA Config**, em **Motores** (406 MB, macOS 15 ou mais novo). O app escolhe o motor pelo formato do modelo. O oMLX guarda no disco o que já leu das conversas, até 10 GB, para voltar a elas rápido; dá para apagar na mesma tela.
  - **oMLX em dois Macs:** modelos MLX das famílias Qwen4 e Qwen3.5 que não cabem em um Mac são divididos em dois. O app instala o motor no segundo Mac, copia o modelo para ele, escolhe a divisão e leva tudo pela conexão cifrada. Medido com o Qwen4 35B em um MacBook Pro M5 Pro (24 GB) e um Mac mini M4 (16 GB) por Thunderbolt: 60 tokens por segundo em código e 50 em texto, contra 31 no llama.cpp com os mesmos Macs. O que falta no oMLX 0.8.9 para isso está em [`MotorMLX`](MotorMLX/LEIA.md).
  - **Segurança:** o motor ([llama.cpp](https://github.com/ggml-org/llama.cpp), licença MIT) roda isolado, só fala com o próprio Mac e só lê o modelo. Entre os Macs, tudo passa pela conexão cifrada do Cluster MAC. O endereço local pede uma chave nova a cada abertura do app.
- **Atualização automática pelos GitHub Releases:** confere o SHA-256 publicado e instala sozinha quando o Mac não está ocupado. Dá para desligar em **Atualizar sozinho**, no menu da barra; aí ela só avisa, exibe banner com progresso real (0–100%) e botão **"Atualizar Agora"**, confirma com **Touch ID (`LocalAuthentication`)** e atualiza o app sozinho de forma atômica (ou abre o `.pkg` no Instalador nativo do macOS com suporte a Touch ID caso o bundle não seja gravável).
- **Discos:** leitura/gravação (MB/s), IOPS, espaço, partições, volumes, saúde e vida útil. Cada disco externo conectado ganha a própria tela.
- **Redes:** Wi-Fi, Ethernet, Thunderbolt, USB, iPhone e VPN, cada uma com seus gráficos, IP e velocidade da ligação.
- **Bateria** dos MacBooks no alto da barra lateral, no menu da barra, em Energia & Temp. e nos gráficos do iPhone, com o tempo restante.
- **Pressão de memória** na barra lateral e no ícone do Dock, com as cores do macOS.
- **Processos:** busca por nome ou PID, ordenação por coluna e opção de finalizar processo (`SIGTERM`).
- **Barra de Menu (Menu Bar):** leitura ao vivo de `CPU %` e temperatura no topo da tela, com popover rápido.
- **Widget na Mesa / Flutuante (Estilo Apple):** painel nativo `NSPanel` sem borda transparente do Liquid Glass, arrastável por qualquer ponto, salva a posição automaticamente, **continua rodando mesmo se você fechar ou encerrar o app (`⌘Q`)** — para removê-lo, basta clicar com o botão direito → **Fechar Widget**.
- **Explicações ao passar o mouse (Hover Help):** barra contextual no rodapé que explica cada gráfico, núcleo, sensor e **como a RAM é calculada no macOS** (`Em Uso = Apps + Wired + Comprimida`).
- **Widget Nativo do macOS (WidgetKit):** tamanhos **Pequeno**, **Médio** e **Grande** (o grande inclui barras de todos os núcleos da CPU, temperaturas e ventoinhas).

## Instalação

### Opção 1: Instalador `.dmg` ou `.pkg`
Baixe a versão mais recente na aba **Releases** do GitHub:
- **`MonitorMac-2.6.0.dmg`**: arraste `MonitorMac.app` para `Applications`.
- **`MonitorMac-2.6.0.pkg`**: assistente padrão do macOS (fecha a versão antiga, substitui `/Applications/MonitorMac.app`, aceita Touch ID e abre a nova versão automaticamente).

> Como o app é assinado localmente (ad-hoc), na primeira abertura no macOS pode ser necessário clicar com o botão direito → **Abrir** (ou permitir em *Ajustes do Sistema → Privacidade e Segurança*).

### Opção 2: Adicionar o Widget Nativo do macOS
1. Clique com o botão direito na Mesa do macOS e escolha **Editar Widgets…**
2. Pesquise por **MonitorMac**.
3. Arraste o tamanho desejado (**Pequeno**, **Médio** ou **Grande**).

### Opção 3: Compilar a partir do código-fonte
Requisitos: macOS 14+ e Xcode 16+.

```bash
# Abrir no Xcode
open MonitorMac.xcodeproj

# Gerar app Release + instaladores DMG e PKG em dist/
chmod +x scripts/build_installer.sh
./scripts/build_installer.sh 2.6.0
```

### App para iPhone / iPad (`iPhone Monitor`)
O mesmo projeto `MonitorMac.xcodeproj` inclui o app nativo **iPhone Monitor** (SwiftUI, modo escuro, português), com monitoramento local do iPhone, modo remoto bidirecional (permite ver o iPhone pelo Mac e o Mac pelo iPhone via `_monitormac._tcp`) e verificador de updates `.ipa` via GitHub Releases.

Para instalar no seu iPhone:
1. Conecte o iPhone ao Mac por cabo (ou Wi-Fi pareado no Xcode).
2. Execute `open MonitorMac.xcodeproj`.
3. No topo do Xcode, selecione o scheme **MonitorMac iOS** e escolha o seu **iPhone**.
4. Pressione **⌘R** (a assinatura automática já está configurada).
5. Na primeira instalação, confie no certificado em *Ajustes → Geral → Gestão de VPN e Dispositivos* no iPhone.

Abas do iPhone:
- **Conversas:** as conversas de todos os aparelhos em uma lista só, com busca, não lidas e ditado em português feito no próprio aparelho. Tocar no círculo de um aparelho mostra só as conversas dele.
- **Macs:** uso, temperatura, bateria (nos portáteis), modelo ligado e tarefas de cada Mac autorizado, com pausar, continuar e cancelar.
- **iPhone:** bateria, processador, memória, espaço, rede, som e tela. Os **apps abertos** aparecem quando há na rede um Mac autorizado com Xcode pareado a este iPhone, porque o iOS não deixa um app ver os outros. "Aberto" quer dizer na memória, não necessariamente na frente.
- **Ajustes:** modo remoto, PIN, internet nas conversas e versão.

## Estrutura do Projeto

- `Shared/` — modelos e monitores compartilhados entre o app e a extensão WidgetKit (`CPUMonitor`, `GPUMonitor`, `MemoryMonitor`, `TelemetrySnapshot`).
- `MonitorMac/Telemetry/` — `ThermalMonitor` (AppleSMC + fallback IOHID), `DiskMonitor`, `NetworkMonitor`, `ProcessMonitor` e `SystemMonitorStore`.
- `MonitorMac/Views/` — interface SwiftUI em modo escuro, `MenuBarView` e `FloatingWidgetView` (widget estilo Apple).
- `MonitorMac/Tasks/` — fila de tarefas, autorização entre Macs e execução do Blender. Testes: compilar em Debug com `SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG` e abrir com `--tasks-test cena.blend pasta`.
- `MonitorMacWidget/` — extensão nativa **WidgetKit** (tamanhos Small, Medium e Large).
- `scripts/build_installer.sh` — script automatizado para compilar e gerar `.dmg` e `.pkg`.
