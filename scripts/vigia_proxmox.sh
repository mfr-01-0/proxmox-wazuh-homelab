#!/bin/bash
# ==============================================================================
# Script: vigia_proxmox.sh
# Ubicación: /usr/local/bin/vigia_proxmox.sh (en el nodo principal Proxmox)
# Descripción: Monitorización integral de Proxmox VE con memoria de estado,
#              detección real de reinicios en LXC/VMs y alertas en español.
# ==============================================================================

# --- CONFIGURACIÓN DE CREDENCIALES Y NODO ---
NODE_ALIAS="nodo-proxmox"          # Nombre identificador del servidor
TOKEN="<TU_TOKEN>"                   # Token del bot generado con @BotFather
CHAT_ID="<TU_CHAT_ID>"               # ID del chat o grupo destino

# Construcción de la URL oficial de la API de Telegram
API_HOST="api.telegram.org"
URL_TG="https://${API_HOST}/bot${TOKEN}/sendMessage"

# Archivo de memoria de estado persistente
STATE_FILE="/var/tmp/vigia_proxmox.state"
touch "$STATE_FILE"

# --- LISTAS DE INSTANCIAS CRÍTICAS A SUPERVISAR (IDs de Proxmox) ---
LXC_CRITICOS=(102 103)               # IDs de contenedores LXC (102: lxc-nas, 103: vulhub)
VMS_CRITICAS=(101)                   # IDs de máquinas virtuales QEMU/KVM (101: wazuh-siem)

# --- UMBRALES DE ALERTA ---
MAX_DISK_SSD=85                      # Porcentaje máximo de uso en disco raíz (SSD)
MAX_DISK_HDD=90                      # Porcentaje máximo de uso en almacenamiento secundario (HDD)
MAX_RAM_PERCENT=90                   # Porcentaje máximo de uso de memoria RAM
MAX_TEMP_C=80                        # Temperatura máxima permitida en CPU (°C)
MIN_UPTIME_SEG=600                   # Tiempo mínimo encendido (600s = 10 min) para alertar de reinicio

# --- FUNCIÓN DE ENVÍO DE MENSAJES A TELEGRAM ---
enviar_alerta() {
    local MENSAJE
    MENSAJE=$(printf "%b" "$1")
    curl -s -X POST "$URL_TG" \
        -d chat_id="$CHAT_ID" \
        -d parse_mode="Markdown" \
        --data-urlencode "text=$MENSAJE" > /dev/null
}

# --- TRADUCCIÓN DE ESTADOS DE PROXMOX AL ESPAÑOL ---
traducir_estado() {
    case "$1" in
        running)   echo "en ejecución" ;;
        stopped)   echo "detenido / apagado" ;;
        paused)    echo "pausado" ;;
        suspended) echo "suspendido" ;;
        *)         echo "${1:-no encontrado}" ;;
    esac
}

# --- GESTOR DE MEMORIA DE ESTADO ---
ALERTAS_NUEVAS=""
RECUPERACIONES=""

evaluar_estado() {
    local CLAVE="$1"
    local ESTADO="$2"
    local MSG_FALLO="$3"
    local MSG_OK="$4"

    if [ "$ESTADO" = "FAIL" ]; then
        if ! grep -qxF "$CLAVE" "$STATE_FILE"; then
            echo "$CLAVE" >> "$STATE_FILE"
            ALERTAS_NUEVAS+="- ${MSG_FALLO}\n"
        fi
    else
        if grep -qxF "$CLAVE" "$STATE_FILE"; then
            sed -i "\|^${CLAVE}$|d" "$STATE_FILE"
            RECUPERACIONES+="- ${MSG_OK}\n"
        fi
    fi
}

# --- 1. DETECCIÓN DE REINICIO RECIENTE DEL NODO PROXMOX ---
UPTIME_NODO=$(awk '{print int($1)}' /proc/uptime)
BOOT_ID_NODO=$(who -b | awk '{print $3"_"$4}')
if [ "$UPTIME_NODO" -lt "$MIN_UPTIME_SEG" ]; then
    CLAVE_BOOT="BOOT_NODO_${BOOT_ID_NODO}"
    if ! grep -qxF "$CLAVE_BOOT" "$STATE_FILE"; then
        sed -i '/^BOOT_NODO_/d' "$STATE_FILE"
        echo "$CLAVE_BOOT" >> "$STATE_FILE"
        ALERTAS_NUEVAS+="- 🔄 *Reinicio detectado:* El nodo \`$NODE_ALIAS\` arrancó hace \`${UPTIME_NODO}s\`\n"
    fi
fi

# --- 2. COMPROBACIÓN DE SERVICIOS CRÍTICOS ---
SERVICIOS=("pvedaemon" "pveproxy" "wazuh-agent")
for SRV in "${SERVICIOS[@]}"; do
    if systemctl is-active --quiet "$SRV"; then
        evaluar_estado "SRV_${SRV}" "OK" "" "🟢 Servicio recuperado: \`$SRV\`"
    else
        evaluar_estado "SRV_${SRV}" "FAIL" "🔴 Servicio caído: \`$SRV\`" ""
    fi
done

# --- 3. COMPROBACIÓN DE CONTENEDORES LXC CRÍTICOS ---
for CTID in "${LXC_CRITICOS[@]}"; do
    ESTADO_CT=$(pct status "$CTID" 2>/dev/null | awk '{print $2}')
    NOMBRE_CT=$(pct config "$CTID" 2>/dev/null | awk '/^hostname:/ {print $2}')
    NOMBRE_CT=${NOMBRE_CT:-"CT-$CTID"}

    if [ "$ESTADO_CT" = "running" ]; then
        evaluar_estado "LXC_${CTID}" "OK" "" "🟢 LXC encendido de nuevo: \`$NOMBRE_CT\` (ID: \`$CTID\`)"
        
        # Obtiene el PID principal del contenedor para calcular su tiempo real encendido
        PID_CT=$(lxc-info -n "$CTID" -p -H 2>/dev/null)
        if [ -n "$PID_CT" ] && [ -d "/proc/$PID_CT" ]; then
            UPTIME_CT=$(ps -o etimes= -p "$PID_CT" | tr -d ' ')
            if [ -n "$UPTIME_CT" ] && [ "$UPTIME_CT" -lt "$MIN_UPTIME_SEG" ]; then
                CLAVE_CT_BOOT="BOOT_LXC_${CTID}_${PID_CT}"
                if ! grep -qxF "$CLAVE_CT_BOOT" "$STATE_FILE"; then
                    sed -i "/^BOOT_LXC_${CTID}_/d" "$STATE_FILE"
                    echo "$CLAVE_CT_BOOT" >> "$STATE_FILE"
                    ALERTAS_NUEVAS+="- 🔄 LXC iniciado/reiniciado: \`$NOMBRE_CT\` (ID: \`$CTID\` | Activo hace \`${UPTIME_CT}s\`)\n"
                fi
            fi
        fi
    else
        ESTADO_TXT=$(traducir_estado "$ESTADO_CT")
        evaluar_estado "LXC_${CTID}" "FAIL" "🛑 LXC detenido/apagado: \`$NOMBRE_CT\` (ID: \`$CTID\` | Estado: \`$ESTADO_TXT\`)" ""
    fi
done

# --- 4. COMPROBACIÓN DE MÁQUINAS VIRTUALES (QEMU/KVM) CRÍTICAS ---
for VMID in "${VMS_CRITICAS[@]}"; do
    ESTADO_VM=$(qm status "$VMID" 2>/dev/null | awk '{print $2}')
    NOMBRE_VM=$(qm config "$VMID" 2>/dev/null | awk '/^name:/ {print $2}')
    NOMBRE_VM=${NOMBRE_VM:-"VM-$VMID"}

    if [ "$ESTADO_VM" = "running" ]; then
        evaluar_estado "VM_${VMID}" "OK" "" "🟢 VM encendida de nuevo: \`$NOMBRE_VM\` (ID: \`$VMID\`)"
        
        # Obtiene el PID del proceso QEMU/KVM de la VM para detectar reinicios recientes
        PID_VM=$(cat "/var/run/qemu-server/${VMID}.pid" 2>/dev/null)
        if [ -n "$PID_VM" ] && [ -d "/proc/$PID_VM" ]; then
            UPTIME_VM=$(ps -o etimes= -p "$PID_VM" | tr -d ' ')
            if [ -n "$UPTIME_VM" ] && [ "$UPTIME_VM" -lt "$MIN_UPTIME_SEG" ]; then
                CLAVE_VM_BOOT="BOOT_VM_${VMID}_${PID_VM}"
                if ! grep -qxF "$CLAVE_VM_BOOT" "$STATE_FILE"; then
                    sed -i "/^BOOT_VM_${VMID}_/d" "$STATE_FILE"
                    echo "$CLAVE_VM_BOOT" >> "$STATE_FILE"
                    ALERTAS_NUEVAS+="- 🔄 VM iniciada/reiniciada: \`$NOMBRE_VM\` (ID: \`$VMID\` | Activa hace \`${UPTIME_VM}s\`)\n"
                fi
            fi
        fi
    else
        ESTADO_TXT=$(traducir_estado "$ESTADO_VM")
        evaluar_estado "VM_${VMID}" "FAIL" "🛑 VM detenida/apagada: \`$NOMBRE_VM\` (ID: \`$VMID\` | Estado: \`$ESTADO_TXT\`)" ""
    fi
done

# --- 5. COMPROBACIÓN DE ALMACENAMIENTO (SSD RAÍZ Y HDD NAS) ---
USO_SSD=$(df -h / | awk 'NR==2 {print $5}' | tr -d '%')
if [ "$USO_SSD" -ge "$MAX_DISK_SSD" ]; then
    evaluar_estado "DISK_SSD" "FAIL" "⚠️ Almacenamiento SSD al *${USO_SSD}%* (Umbral: ${MAX_DISK_SSD}%)" ""
else
    evaluar_estado "DISK_SSD" "OK" "" "✅ Almacenamiento SSD normalizado (*${USO_SSD}%*)"
fi

if mountpoint -q /mnt/nas-hdd; then
    USO_HDD=$(df -h /mnt/nas-hdd | awk 'NR==2 {print $5}' | tr -d '%')
    if [ "$USO_HDD" -ge "$MAX_DISK_HDD" ]; then
        evaluar_estado "DISK_HDD" "FAIL" "⚠️ Almacenamiento HDD (NAS) al *${USO_HDD}%* (Umbral: ${MAX_DISK_HDD}%)" ""
    else
        evaluar_estado "DISK_HDD" "OK" "" "✅ Almacenamiento HDD (NAS) normalizado (*${USO_HDD}%*)"
    fi
fi

# --- 6. COMPROBACIÓN DE USO DE MEMORIA RAM ---
USO_RAM=$(free | awk '/Mem:/ {printf("%.0f"), $3/$2 * 100}')
if [ "$USO_RAM" -ge "$MAX_RAM_PERCENT" ]; then
    evaluar_estado "RAM_NODO" "FAIL" "⚠️ Memoria RAM al *${USO_RAM}%* (Umbral: ${MAX_RAM_PERCENT}%)" ""
else
    evaluar_estado "RAM_NODO" "OK" "" "✅ Memoria RAM normalizada (*${USO_RAM}%*)"
fi

# --- 7. COMPROBACIÓN DE TEMPERATURA DE CPU ---
if command -v sensors &> /dev/null; then
    TEMP_ACTUAL=$(sensors | grep -E "Package id 0:|Tctl:|Core 0:" | grep -oE '\+[0-9]+' | tr -d '+' | head -n1)
    if [ -n "$TEMP_ACTUAL" ]; then
        if [ "$TEMP_ACTUAL" -ge "$MAX_TEMP_C" ]; then
            evaluar_estado "TEMP_CPU" "FAIL" "🔥 Temperatura CPU elevada: *${TEMP_ACTUAL}°C* (Umbral: ${MAX_TEMP_C}°C)" ""
        else
            evaluar_estado "TEMP_CPU" "OK" "" "✅ Temperatura CPU normalizada (*${TEMP_ACTUAL}°C*)"
        fi
    fi
fi

# --- ENVÍO DE NOTIFICACIONES ---
FECHA=$(date "+%Y-%m-%d %H:%M:%S")

if [ -n "$ALERTAS_NUEVAS" ]; then
    PAYLOAD_ALERTA="🚨 *ALERTA DE INFRAESTRUCTURA* (\`$NODE_ALIAS\`)\n📅 *Fecha:* \`$FECHA\`\n\n*Nuevas incidencias detectadas:*\n$ALERTAS_NUEVAS"
    enviar_alerta "$PAYLOAD_ALERTA"
fi

if [ -n "$RECUPERACIONES" ]; then
    PAYLOAD_OK="✅ *INCIDENCIA RESUELTA* (\`$NODE_ALIAS\`)\n📅 *Fecha:* \`$FECHA\`\n\n*Servicios/recursos recuperados:*\n$RECUPERACIONES"
    enviar_alerta "$PAYLOAD_OK"
fi
