#!/bin/bash
# ==============================================================================
# Script: vigia_proxmox.sh
# Ubicación: /usr/local/bin/vigia_proxmox.sh (en el nodo principal Proxmox)
# Descripción: Monitorización de salud, almacenamiento híbrido (SSD/HDD),
#              temperatura y servicios críticos (Proxmox + Wazuh Agent)
#              con envío de alertas a Telegram.
# ==============================================================================

# --- CONFIGURACIÓN DE CREDENCIALES Y NODO ---
NODE_ALIAS="legion-proxmox"          # Nombre identificador del servidor
TOKEN="<TU_TOKEN>"                   # Token del bot generado con @BotFather
CHAT_ID="<TU_CHAT_ID>"               # ID del chat o grupo destino

# Construcción de la URL oficial de la API de Telegram
API_HOST="api.telegram.org"
URL_TG="https://${API_HOST}/bot${TOKEN}/sendMessage"

# --- UMBRALES DE ALERTA ---
MAX_DISK_SSD=85                      # Porcentaje máximo de uso en disco raíz (SSD)
MAX_DISK_HDD=90                      # Porcentaje máximo de uso en almacenamiento secundario (HDD)
MAX_RAM_PERCENT=90                   # Porcentaje máximo de uso de memoria RAM
MAX_TEMP_C=80                        # Temperatura máxima permitida en CPU (°C)

# --- FUNCIÓN DE ENVÍO DE ALERTA A TELEGRAM ---
enviar_alerta() {
    local MENSAJE
    # Interpreta los saltos de línea (\n) antes de enviar
    MENSAJE=$(printf "%b" "$1")
    curl -s -X POST "$URL_TG" \
        -d chat_id="$CHAT_ID" \
        -d parse_mode="Markdown" \
        --data-urlencode "text=$MENSAJE" > /dev/null
}

# Variable acumuladora donde se irán sumando todas las incidencias detectadas
ALERTAS=""

# --- 1. COMPROBACIÓN DE SERVICIOS CRÍTICOS ---
SERVICIOS=("pvedaemon" "pveproxy" "wazuh-agent")
for SRV in "${SERVICIOS[@]}"; do
    if ! systemctl is-active --quiet "$SRV"; then
        ALERTAS+="- 🔴 Servicio caído: \`$SRV\`\n"
    fi
done

# --- 2. COMPROBACIÓN DE ALMACENAMIENTO (SSD RAÍZ Y HDD NAS) ---
# Disco principal / raíz (SSD)
USO_SSD=$(df -h / | awk 'NR==2 {print $5}' | tr -d '%')
if [ "$USO_SSD" -ge "$MAX_DISK_SSD" ]; then
    ALERTAS+="- ⚠️ Almacenamiento SSD al *${USO_SSD}%* (Umbral: ${MAX_DISK_SSD}%)\n"
fi

# Disco secundario / NAS (solo se evalúa si el punto de montaje existe y está montado)
if mountpoint -q /mnt/nas-hdd; then
    USO_HDD=$(df -h /mnt/nas-hdd | awk 'NR==2 {print $5}' | tr -d '%')
    if [ "$USO_HDD" -ge "$MAX_DISK_HDD" ]; then
        ALERTAS+="- ⚠️ Almacenamiento HDD (NAS) al *${USO_HDD}%* (Umbral: ${MAX_DISK_HDD}%)\n"
    fi
fi

# --- 3. COMPROBACIÓN DE USO DE MEMORIA RAM ---
USO_RAM=$(free | awk '/Mem:/ {printf("%.0f"), $3/$2 * 100}')
if [ "$USO_RAM" -ge "$MAX_RAM_PERCENT" ]; then
    ALERTAS+="- ⚠️ Memoria RAM al *${USO_RAM}%* (Umbral: ${MAX_RAM_PERCENT}%)\n"
fi

# --- 4. COMPROBACIÓN DE TEMPERATURA DE CPU (REQUIERE LM-SENSORS) ---
if command -v sensors &> /dev/null; then
    # Extrae la temperatura principal tanto en procesadores Intel (Package/Core) como AMD (Tctl)
    TEMP_ACTUAL=$(sensors | grep -E "Package id 0:|Tctl:|Core 0:" | grep -oE '\+[0-9]+' | tr -d '+' | head -n1)
    if [ -n "$TEMP_ACTUAL" ] && [ "$TEMP_ACTUAL" -ge "$MAX_TEMP_C" ]; then
        ALERTAS+="- 🔥 Temperatura CPU elevada: *${TEMP_ACTUAL}°C* (Umbral: ${MAX_TEMP_C}°C)\n"
    fi
fi

# --- EJECUCIÓN DE NOTIFICACIÓN SI HAY INCIDENCIAS ---
if [ -n "$ALERTAS" ]; then
    FECHA=$(date "+%Y-%m-%d %H:%M:%S")
    PAYLOAD="🚨 *ALERTA DE INFRAESTRUCTURA* (\`$NODE_ALIAS\`)\n📅 *Fecha:* \`$FECHA\`\n\n*Incidencias detectadas:*\n$ALERTAS"
    enviar_alerta "$PAYLOAD"
fi
