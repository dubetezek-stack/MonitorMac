# MonitorMac

Monitor de desempenho nativo para **macOS** (Swift + SwiftUI) inspirado no **Gerenciador de Tarefas do Windows**, feito sob medida para Macs com **Apple Silicon** (também compatível com Intel), em **português (pt-BR)** e **modo escuro**.

## Recursos

- **CPU (Geral e Por Núcleo):** gráficos em tempo real separados por tier de desempenho (ex.: **Super** em âmbar e **Performance** em azul no Apple M5 Pro), além de processos, threads, carga média e tempo ativo.
- **GPU (Motores e Memória):** grade 2×2 com **Uso Total (Device)**, **Renderer (3D / Compute)**, **Tiler (Geometria)** e **Memória GPU (Unificada)**, mais versão do Metal e contagem de núcleos.
  - *Nota técnica:* no Apple Silicon, o macOS não expõe o uso individual por núcleo da GPU para apps; por isso a telemetria é exibida por motor gráfico (como no Windows Task Manager).
- **Memória Unificada:** histórico de 60 segundos + barra de composição (`Apps`, `Sistema / Wired`, `Comprimida`, `Cache` e `Livre`), uso de swap e pressão de memória.
- **Temperatura e Ventoinhas (`AppleSMC`, sem `sudo`):** gráficos de 60s de CPU e GPU, cards de temperatura (`CPU Die`, `GPU Die`, `SoC / Memória`, `SSD NAND`, `Bateria`, `Sistema / Chassi`), estado térmico do macOS e velocidade das ventoinhas em RPM.
- **Disco (SSD) e Rede:** leitura/gravação (MB/s), IOPS, espaço livre, download/upload (Mbps), interface ativa, IPv4 e total da sessão.
- **Processos:** busca por nome ou PID, ordenação por coluna e opção de finalizar processo (`SIGTERM`).
- **Barra de Menu (Menu Bar):** leitura ao vivo de `CPU %` e temperatura no topo da tela, com popover rápido.
- **Widget na Mesa / Flutuante (Estilo Apple):** painel nativo `NSPanel` sem borda transparente do Liquid Glass, arrastável por qualquer ponto, salva a posição automaticamente, **continua rodando mesmo se você fechar ou encerrar o app (`⌘Q`)** — para removê-lo, basta clicar com o botão direito → **Fechar Widget**.
- **Explicações ao passar o mouse (Hover Help):** barra contextual no rodapé que explica cada gráfico, núcleo, sensor e **como a RAM é calculada no macOS** (`Em Uso = Apps + Wired + Comprimida`).
- **Widget Nativo do macOS (WidgetKit):** tamanhos **Pequeno**, **Médio** e **Grande** (o grande inclui barras de todos os núcleos da CPU, temperaturas e ventoinhas).

## Instalação

### Opção 1: Instalador `.dmg` ou `.pkg`
Baixe a versão mais recente na aba **Releases** do GitHub:
- **`MonitorMac-1.1.0.dmg`**: abra e arraste `MonitorMac.app` para `Applications`.
- **`MonitorMac-1.1.0.pkg`**: assistente padrão do macOS (instala em `/Applications/MonitorMac.app` e registra automaticamente o widget nativo).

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
./scripts/build_installer.sh 1.1.0
```

## Estrutura do Projeto

- `Shared/` — modelos e monitores compartilhados entre o app e a extensão WidgetKit (`CPUMonitor`, `GPUMonitor`, `MemoryMonitor`, `TelemetrySnapshot`).
- `MonitorMac/Telemetry/` — `ThermalMonitor` (AppleSMC + fallback IOHID), `DiskMonitor`, `NetworkMonitor`, `ProcessMonitor` e `SystemMonitorStore`.
- `MonitorMac/Views/` — interface SwiftUI em modo escuro, `MenuBarView` e `FloatingWidgetView` (widget estilo Apple).
- `MonitorMacWidget/` — extensão nativa **WidgetKit** (tamanhos Small, Medium e Large).
- `scripts/build_installer.sh` — script automatizado para compilar e gerar `.dmg` e `.pkg`.
