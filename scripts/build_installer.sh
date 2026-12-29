#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-1.0.0}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="MonitorMac"
BUILD_DIR="$ROOT/build/Release"
APP_PATH="$BUILD_DIR/${APP_NAME}.app"
DIST_DIR="$ROOT/dist"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/monitormac-pkg.XXXXXX")"

cleanup() {
  rm -rf "$WORK"
}
trap cleanup EXIT

echo "==> [1/5] Compilando ${APP_NAME} ${VERSION} (Release)..."
xcodebuild \
  -project "$ROOT/${APP_NAME}.xcodeproj" \
  -scheme "$APP_NAME" \
  -configuration Release \
  CONFIGURATION_BUILD_DIR="$BUILD_DIR" \
  build

echo "==> [2/5] Verificando assinatura de código..."
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

mkdir -p "$DIST_DIR"
rm -f "$DIST_DIR/${APP_NAME}-${VERSION}.dmg" "$DIST_DIR/${APP_NAME}-${VERSION}.pkg"

echo "==> [3/5] Gerando instalador DMG..."
DMG_STAGE="$WORK/dmg-stage"
mkdir -p "$DMG_STAGE"
ditto "$APP_PATH" "$DMG_STAGE/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGE/Applications"

cat > "$DMG_STAGE/LEIA-ME.txt" <<'EOF'
MonitorMac — Instalacao
=======================

1. Arraste "MonitorMac.app" para a pasta "Applications" (Aplicativos).
2. Abra o MonitorMac pela pasta Aplicativos ou Spotlight.
3. Para adicionar o widget nativo do macOS:
   - Clique com o botao direito na Mesa -> "Editar Widgets..."
   - Pesquise por "MonitorMac" e arraste o tamanho desejado (Pequeno, Medio ou Grande).
4. Para o Widget Flutuante / Mesa estilo Apple:
   - Clique em "Widget Flutuante" no rodape da barra lateral do app.
   - Arraste para qualquer lugar da tela (a posicao e salva automaticamente).
   - Passe o mouse no canto superior direito para alternar entre "Na Mesa" e "Sempre no Topo (HUD)".
EOF

DMG_OUT="$DIST_DIR/${APP_NAME}-${VERSION}.dmg"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_OUT"

echo "==> Verificando DMG..."
hdiutil verify "$DMG_OUT"

echo "==> [4/5] Gerando instalador PKG..."
PKG_SCRIPTS="$WORK/pkg-scripts"
PKG_RESOURCES="$WORK/resources"
mkdir -p "$PKG_SCRIPTS" "$PKG_RESOURCES"

cat > "$PKG_SCRIPTS/postinstall" <<'EOF'
#!/usr/bin/env bash
if [ -d "/Applications/MonitorMac.app" ]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R -trusted /Applications/MonitorMac.app || true
fi
exit 0
EOF
chmod +x "$PKG_SCRIPTS/postinstall"

COMPONENT_PKG="$WORK/${APP_NAME}-component.pkg"
pkgbuild \
  --component "$APP_PATH" \
  --install-location "/Applications" \
  --scripts "$PKG_SCRIPTS" \
  --identifier "com.monitormac.app" \
  --version "$VERSION" \
  "$COMPONENT_PKG"

cat > "$PKG_RESOURCES/welcome.html" <<EOF
<!DOCTYPE html>
<html lang="pt-BR">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, sans-serif; color: #222; font-size: 13px; line-height: 1.5; }
h1 { font-size: 18px; margin-bottom: 8px; }
</style></head>
<body>
<h1>Bem-vindo ao MonitorMac ${VERSION}</h1>
<p>Este instalador copiará o <strong>MonitorMac</strong> para a pasta <strong>Aplicativos</strong> e registrará automaticamente a extensão de widget nativo do macOS.</p>
<p>Recursos incluídos:</p>
<ul>
  <li>Monitoramento de CPU por núcleo (Super e Performance)</li>
  <li>GPU por motores (Device, Renderer, Tiler) e memória unificada</li>
  <li>Temperaturas e ventoinhas em tempo real via AppleSMC</li>
  <li>Barra de Menu, Widget estilo Apple na Mesa e WidgetKit nativo</li>
</ul>
</body>
</html>
EOF

cat > "$PKG_RESOURCES/conclusion.html" <<'EOF'
<!DOCTYPE html>
<html lang="pt-BR">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, sans-serif; color: #222; font-size: 13px; line-height: 1.5; }
h1 { font-size: 18px; margin-bottom: 8px; }
</style></head>
<body>
<h1>Instalação concluída!</h1>
<p>O <strong>MonitorMac</strong> foi instalado em <strong>/Applications/MonitorMac.app</strong>.</p>
<p>Você já pode abri-lo pelo Launchpad, Spotlight ou pasta Aplicativos.</p>
<p>Para usar o widget nativo, clique com o botão direito na Mesa → <em>Editar Widgets…</em> → pesquise por <strong>MonitorMac</strong>.</p>
</body>
</html>
EOF

cat > "$WORK/distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>${APP_NAME} ${VERSION}</title>
    <welcome file="welcome.html" mime-type="text/html"/>
    <conclusion file="conclusion.html" mime-type="text/html"/>
    <options customize="never" require-scripts="false" hostArchitectures="arm64,x86_64"/>
    <domains enable_localSystem="true"/>
    <choices-outline>
        <line choice="default">
            <line choice="com.monitormac.app"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="com.monitormac.app" visible="false">
        <pkg-ref id="com.monitormac.app"/>
    </choice>
    <pkg-ref id="com.monitormac.app" version="${VERSION}" onConclusion="none">${APP_NAME}-component.pkg</pkg-ref>
</installer-gui-script>
EOF

PKG_OUT="$DIST_DIR/${APP_NAME}-${VERSION}.pkg"
productbuild \
  --distribution "$WORK/distribution.xml" \
  --package-path "$WORK" \
  --resources "$PKG_RESOURCES" \
  "$PKG_OUT"

echo "==> [5/5] Verificando pacote PKG..."
xar -tf "$PKG_OUT"

echo ""
echo "Instaladores gerados com sucesso:"
ls -lh "$DMG_OUT" "$PKG_OUT"
