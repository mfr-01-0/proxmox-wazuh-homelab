#!/bin/bash
# ==============================================================================
# Script: vigia_proxmox.sh
# Descripción: Monitorización de salud, almacenamiento híbrido (SSD/HDD) y 
#              servicios críticos (Proxmox + Wazuh Agent) con alerta webhook.
# ==============================================================================

# --- CONFIGURACIÓN (Rellenar en entorno de producción con variables de entorno) ---
NODE_ALIAS="proxmox-node-01"
WEBHOOK_URL="${WEBHOOK_ALERT_URL:-https://telegram.org<TOKEN>/sendMessage}"
CHAT_ID="${WEBHOOK_CHAT_ID:-<CHAT_ID>}"

# Umbrales de alerta
MAX_DISK_SSD=85
MAX_DISK_HDD=90
MAX_RAM_PERCENT=90
MAX_TEMP_C=80

# --- FUNCIÓN DE ENVÍO DE ALERTA ---
enviar_alerta() {
    local MENSAJE="$1"
    curl -s -X POST "$WEBHOOK_URL" \
        -d chat_id="$CHAT_ID" \
        -d parse_mode="Markdown" \
        -d text="$MENSAJE" > /dev/null
}

ALERTAS=""

# 1. Comprobar estado de servicios críticos
SERVICIOS=("pvedaemon" "pveproxy" "wazuh-agent")
for SRV in "${SERVICIOS[@]}"; do
    if ! systemctl is-active --quiet "$SRV"; then
        ALERTAS+="- 🔴 Servicio caído: *$SRV*\n"
    fi
done

# 2. Comprobar uso de almacenamiento (SSD raíz y punto de montaje HDD NAS)
USO_SSD=$(df -h / | awk 'NR==2 {print $5}' | tr -d '%')
if [ "$USO_SSD" -ge "$MAX_DISK_SSD" ]; then
    ALERTAS+="- ⚠️ Almacenamiento SSD al *${USO_SSD}%* (Umbral: ${MAX_DISK_SSD}%)\n"
fi

# Ajustar ruta del punto de montaje del HDD si aplica (ej. /mnt/nas-hdd)
if mountpoint -q /mnt/nas-hdd; then
    USO_HDD=$(df -h /mnt/nas-hdd | awk 'NR==2 {print $5}' | tr -d '%')
    if [ "$USO_HDD" -ge "$MAX_DISK_HDD" ]; then
        ALERTAS+="- ⚠️ Almacenamiento HDD (NAS) al *${USO_HDD}%* (Umbral: ${MAX_DISK_HDD}%)\n"
    fi
fi

# 3. Comprobar uso de memoria RAM
USO_RAM=$(free | awk '/Mem:/ {printf("%.0f"), $3/$2 * 100}')
if [ "$USO_RAM" -ge "$MAX_RAM_PERCENT" ]; then
    ALERTAS+="- ⚠️ Memoria RAM al *${USO_RAM}%* (Umbral: ${MAX_RAM_PERCENT}%)\n"
fi

# 4. Comprobar temperatura de CPU (requiere lm-sensors)
if command -v sensors &> /dev/null; then
    TEMP_ACTUAL=$(sensors | awk '/Package id 0:|Tctl:/ {print $4}' | tr -d '+°C' | cut -d'.' -f1 | head -n1)
    if [ -n "$TEMP_ACTUAL" ] && [ "$TEMP_ACTUAL" -ge "$MAX_TEMP_C" ]; then
        ALERTAS+="- 🔥 Temperatura CPU elevada: *${TEMP_ACTUAL}°C* (Umbral: ${MAX_TEMP_C}°C)\n"
    fi
fi

# --- EJECUCIÓN DE NOTIFICACIÓN ---
if [ -n "$ALERTAS" ]; then
    FECHA=$(date "+%Y-%m-%d %H:%M:%S")
    PAYLOAD="🚨 *ALERTA DE INFRAESTRUCTURA [$NODE_ALIAS]* 🚨\n📅 *Fecha:* $FECHA\n\n*Incidencias detectadas:*\n$ALERTAS"
    enviar_alerta "$PAYLOAD"
fi
