# proxmox-wazuh-homelab
Arquitectura de laboratorio doméstico con Proxmox VE, Wazuh SIEM, LXC NAS y Vulhub
# 🖥️ Homelab Infrastructure: Proxmox VE, Wazuh SIEM, Tailscale Mesh, LXC NAS & Vulhub

Este repositorio documenta la arquitectura, despliegue, segmentación de red, bastionado (*hardening*) y resolución de cuellos de botella de mi laboratorio doméstico de ciberseguridad y sistemas virtualizado sobre **Proxmox VE**.

El entorno combina una pila defensiva completa (**Blue Team** mediante **Wazuh SIEM/XDR**, **Suricata NIDS** y **Linux Auditd** monitorizando el 100 % de los activos y parcheo automático continuo), acceso remoto cifrado *Zero-Trust* mediante **Tailscale**, segmentación estricta por subredes y firewall, y un laboratorio de pruebas ofensivas (**Red Team / Pentesting** basado en **Vulhub**), optimizado bajo una arquitectura de almacenamiento híbrido.

---

## 🏗️ 1. Arquitectura del Sistema y Segmentación de Red

El servidor anfitrión ejecuta **Proxmox VE (basado en Debian 13 / Trixie)** separando las cargas de trabajo críticas de cómputo del almacenamiento masivo y dividiendo la infraestructura en **subredes aisladas mediante el Firewall de Proxmox**. **Todos los activos (Host, VMs y contenedores LXC) cuentan con `wazuh-agent` y `auditd` instalados**, además de inspección de red con **Suricata**, reportando telemetría en tiempo real al servidor central.

```text
+-----------------------------------------------------------------------------------+
|                          HOST: Proxmox VE (Debian 13)                             |
|           [ wazuh-agent + Suricata NIDS + Auditd + Tailscale + Firewall ]         |
|                                                                                   |
|  +---------------------------------------+     +-------------------------------+  |
|  |       Almacenamiento Rápido (SSD)     |     |   Almacenamiento Masivo (HDD) |  |
|  |                                       |     |                               |  |
|  |  [ SUBRED DE GESTIÓN Y SEGURIDAD ]    |     |  - Punto de Montaje NAS       |  |
|  |  +---------------------------------+  |     |  - Discos Virtuales VHDX      |  |
|  |  | VM: Wazuh Server (Debian 13)    |  |     |                               |  |
|  |  | (Indexer + Server + Dashboard)  |  |     +---------------|---------------+  |
|  |  +---------------------------------+  |                     |                  |
|  |  +---------------------------------+  |                     |                  |
|  |  | LXC: NAS FileServer (Samba/SMB) |------------------------+                  |
|  |  | [ wazuh-agent + auditd ]        |  |                                        |
|  |  +---------------------------------+  |                                        |
|  |                                       |                                        |
|  |  ======== FIREWALL ISOLATION ======== | (Solo puertos 1514/1515 hacia SIEM)    |
|  |                                       |                                        |
|  |  [ SUBRED AISLADA DE LABORATORIO ]    |                                        |
|  |  +---------------------------------+  |                                        |
|  |  | LXC: Vulhub Pentesting Lab      |  |                                        |
|  |  | (Docker + Entornos Vulnerables) |  |                                        |
|  |  | [ wazuh-agent + auditd ]        |  |                                        |
|  |  +---------------------------------+  |                                        |
|  +---------------------------------------+                                        |
+---------------------|---------------------------------------|---------------------+
                      | Red Local (192.168.X.X)               | Red Mesh Cifrada
                      v                                       | (Tailscale VPN)
+-----------------------------------+                         |
|   CLIENTE LOCAL: Windows PC       |                         v
| - Unidad SMB + VHDX en NTFS       |     +---------------------------------------+
| - Control QoS (NetQoS)            |     |      ACCESO REMOTO Y ADMINISTRACIÓN     |
|                                   |     |                                       |
+-----------------------------------+     |  +---------------------------------+  |
                                          |  | Estación Arch Linux             |  |
                                          |  | (Auditoría / Pentesting / SSH)  |  |
                                          |  +---------------------------------+  |
                                          |  +---------------------------------+  |
                                          |  | Dispositivo Móvil (Android/iOS) |  |
                                          |  | (Gestión y Alertas Telegram)    |  |
                                          |  +---------------------------------+  |
                                          +---------------------------------------+
```

### Especificaciones de Diseño e Inventario
* **Segmentación por Subredes y Firewall de Proxmox:** Separación lógica entre la red de gestión/producción (Host Proxmox, Wazuh SIEM, LXC NAS) y la subred aislada de detonación (LXC Vulhub) para prevenir movimientos laterales durante las prácticas de explotación.
* **Acceso Remoto Zero-Trust (Tailscale):** Interconexión cifrada mediante WireGuard entre el nodo Proxmox, la estación **Arch Linux** y el **dispositivo móvil**, permitiendo administrar el servidor por SSH, consultar el dashboard de Wazuh y recibir alertas críticas desde cualquier ubicación sin abrir puertos en el router (*Zero Port Forwarding*).
* **Estación Arch Linux:** Entorno principal en Linux utilizado para administración remota, ejecución de scripts de monitorización y lanzamiento de pruebas de penetración contra el laboratorio Vulhub.
* **Monitorización Integral (`wazuh-agent`):** Cobertura total de visibilidad, detección de intrusiones (HIDS), integridad de archivos (FIM) y escaneo de vulnerabilidades en el nodo Proxmox, las máquinas virtuales y los contenedores LXC.
* **Detección de Intrusiones de Red — Suricata NIDS:** Inspección profunda de paquetes (DPI) sobre las interfaces de red del laboratorio con reglas *Emerging Threats*, enviando alertas en formato `eve.json` directamente a Wazuh para detectar escaneos, exploits de red y tráfico malicioso en tiempo real.
* **Auditoría a Nivel de Kernel — Linux Audit (`auditd`):** Monitorización granular de llamadas al sistema (*syscalls*), ejecución de comandos (`execve`), escalada de privilegios y acceso a ficheros críticos, correlacionado con las reglas de Wazuh.
* **VM Centralizada — Wazuh SIEM (Debian 13):** Máquina virtual dedicada sobre SSD que aloja el *stack* completo de Wazuh (Manager, Indexer y Dashboard).
* **LXC — Laboratorio Vulhub:** Contenedor ligero desplegado sobre SSD con entornos vulnerables preconfigurados para practicar explotación de CVEs reales mientras se analizan tanto las alertas de red (**Suricata**) como de sistema (**Auditd/Wazuh**) en un flujo completo *Purple Team*.
* **LXC — Servidor NAS (Samba/SMB):** Contenedor ligero en SSD con un punto de montaje vinculado a un **HDD** de alta capacidad para almacenamiento masivo.

---

## 🛡️ 2. Seguridad Perimetral, Detección Avanzada y Parcheo Automático

### Políticas de Firewall y Aislamiento de Subredes (Proxmox Firewall)
Para evitar que un compromiso dentro de los contenedores vulnerables de **Vulhub** afecte a la infraestructura principal, se implementaron reglas granulares a nivel de hipervisor:
* **Bloqueo de Movimiento Lateral (`DROP`):** Tráfico saliente desde la subred de laboratorio hacia la interfaz de administración de Proxmox (puerto `8006`), hacia la red doméstica principal y hacia el servidor NAS bloqueado por defecto.
* **Excepción de Telemetría (`ACCEPT`):** Únicamente se permite tráfico saliente desde el contenedor Vulhub hacia la IP de la VM Wazuh en los puertos **`1514/TCP`** (envío de eventos/logs) y **`1515/TCP`** (registro de agente), manteniendo el 100 % de visibilidad en el SIEM sin comprometer el aislamiento.
* **Control de Acceso Entrante (`IN`):** Acceso a los servicios vulnerables de Vulhub restringido exclusivamente a las IPs autorizadas de las máquinas atacantes (Estación Arch Linux / Cliente Windows).

### Visibilidad Multicapa (Suricata + Auditd + Wazuh)
* **Capa de Red (Suricata):** Ingesta del registro `/var/log/suricata/eve.json` en `ossec.conf` para correlacionar firmas de ataques web, intentos de explotación contra el contenedor Vulhub y anomalías de tráfico.
* **Capa de Sistema (Auditd):** Reglas de auditoría activas en `/etc/audit/rules.d/` para registrar ejecución de binarios, modificaciones en `/etc/pve/`, cambios de permisos y sesiones privilegiadas, permitiendo trazar la cadena de ataque completa (*Kill Chain*) dentro del SIEM.

### Diagnóstico Inicial y Remediación con Wazuh
Tras desplegar `wazuh-agent` en el host Proxmox, las VMs y los contenedores LXC, el módulo *Vulnerability Detection* reportó en el nodo anfitrión un total de **241 vulnerabilidades** (47 Críticas, 64 Altas, 115 Medias y 15 Bajas).

* **Análisis de superficie de ataque:** El 100 % de las alertas críticas del nodo se concentraban en librerías internas de **Perl** (`libtemplate-perl`, `perl-base`, `libjson-xs-perl`), componentes esenciales sobre los que corre la API y la interfaz web de Proxmox (`pvedaemon` y `pveproxy`).
* **Riesgo de escalada local:** Se identificaron vulnerabilidades de severidad alta en `rsyslog` y `criu` con potencial de escalada de privilegios o escape de contenedor.
* **Remediación aplicada:** Actualización integral de paquetes (`apt update && apt full-upgrade -y`), recarga de servicios en memoria (`systemctl restart pvedaemon pveproxy`) y sincronización forzada del inventario de paquetes (`systemctl restart wazuh-agent`).

### Parcheo Automático Continuo (`unattended-upgrades`)
Para evitar que vuelvan a acumularse vulnerabilidades críticas entre revisiones manuales, toda la infraestructura cuenta con **`unattended-upgrades`** activo:
* **Instalación autónoma de parches:** Cada vez que los repositorios oficiales de seguridad de Debian (`Debian-Security`) o Proxmox publican un parche nuevo, el sistema lo descarga e instala automáticamente en segundo plano sin intervención manual.
* **Cierre automático en SIEM:** Tras aplicarse el parche, *Syscollector* actualiza el inventario del agente y cierra automáticamente las alertas de CVEs en el dashboard de Wazuh.

### 🔔 Sistema de Vigilancia y Alertas por Bot de Telegram 
Como capa adicional de observabilidad fuera de banda, un script automatizado supervisa la disponibilidad de servicios críticos (`pvedaemon`, `pveproxy`, `wazuh-agent`, `suricata`, `auditd`), temperaturas y umbrales del almacenamiento híbrido (SSD/HDD), enviando notificaciones instantáneas vía **Bot de Telegram** al dispositivo móvil y a la estación Arch Linux:

### 1. Alerta de Integridad de Archivos (Wazuh SIEM - `custom-telegram`)

> 🚨 **ALERTA WAZUH SIEM**  
> 💻 **Máquina:** `nodo-proxmox`  
> ⚠️ **Nivel:** `7` | **Regla:** `550`  
> 🌐 **IP Origen:** `192.168.0.200`  
> 📋 **Detalle:** Integrity checksum changed.  
> 📄 **Archivo:** `/etc/ssh/sshd_config`  
> ⚙️ **Modo:** `tiempo real`  
> 🕒 **Modificado:** `2027-01-01 20:08:00`  
> 🔄 **Cambios:** `tamaño, permisos, usuario propietario (UID), MD5, SHA256, fecha de modificación`  
> 📝 **Diferencias:**
> ```diff
> < PermitRootLogin no
> > PermitRootLogin yes
> ```

### ⚙️ Despliegue y Automatización (`vigia_proxmox.sh`)

1. **Crear el script y asignar permisos restrictivos** (para proteger el token de Telegram):
   ```bash
   nano /usr/local/bin/vigia_proxmox.sh
   chmod 700 /usr/local/bin/vigia_proxmox.sh
   chown root:root /usr/local/bin/vigia_proxmox.sh
   ```

2. **Asegurar el `PATH` completo en el inicio del script** (imprescindible para que `cron` encuentre los binarios `pct`, `qm` y `lxc-info` de Proxmox):
   ```bash
   PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
   ```

3. **Programar la ejecución automática en el `crontab` de `root`** (cada 1 minuto para alertas prácticamente instantáneas, o `*/5 * * * *` para cada 5 minutos):
   ```bash
   (crontab -l 2>/dev/null; echo "* * * * * /usr/local/bin/vigia_proxmox.sh") | crontab -
   ```

4. **Verificar que la tarea está activa:**
   ```bash
   crontab -l
   ```

### 2. Alerta de Infraestructura, LXC/VMs y Recursos (`vigia_proxmox.sh`)

> 🚨 **ALERTA DE INFRAESTRUCTURA** (`nodo-proxmox`)  
> 📅 **Fecha:** `2027-01-01 20:21:00`  
>  
> **Nuevas incidencias detectadas:**  
> - 🛑 vm detenido/apagado: `wazuh-siem` (ID: `100` | Estado: `stopped`)  
> - 🔄 LXC reiniciado recientemente: `lxc-nas` (ID: `101` | Activo hace `45s`)  
> - ⚠️ Memoria RAM al **92%** (Umbral: 90%)

---

### 3. Notificación Automática de Recuperación (`vigia_proxmox.sh`)

> ✅ **INCIDENCIA RESUELTA** (`nodo-proxmox`)  
> 📅 **Fecha:** `2027-01-01 20:26:00`  
>  
> **Servicios/recursos recuperados:**  
> - 🟢 VM encendido de nuevo: `wazuh-siem` (ID: `100`)  
> - ✅ Memoria RAM normalizada (**68%**)
---

## ⚙️ 3. Troubleshooting: Almacenamiento de Aplicaciones Pesadas en NAS (SMB + VHDX)

### El Problema
Al intentar instalar aplicaciones y videojuegos de gran tamaño (>100 GB) directamente sobre un recurso compartido de red **SMB** alojado en el LXC NAS, los instaladores fallaban al 100 % debido a:
1. **Incompatibilidad de sistema de archivos:** Los gestores de instalación requieren permisos nativos de **NTFS**, bloqueos de archivos y enlaces simbólicos que el protocolo SMB estándar no emula de forma transparente.
2. **Cuello de botella en escritura aleatoria (HDD):** La descarga simultánea de múltiples fragmentos saturaba las operaciones de entrada/salida (IOPS) del HDD mecánico, provocando tiempos de espera superiores a 80 segundos por transacción y la caducidad de los tokens de descarga HTTP (`Result code 408`).

### La Solución Implementada
1. **Encapsulamiento en Disco Virtual (VHDX):** Creación de un disco duro virtual dinámico de 250 GB dentro del recurso compartido del NAS mediante `diskpart`, formateado nativamente en **NTFS** en el cliente Windows:
   ```cmd
   diskpart
   create vdisk file="\\192.168.X.X\NAS\Storage.vhdx" maximum=256000 type=expandable
   select vdisk file="\\192.168.X.X\NAS\Storage.vhdx"
   attach vdisk
   convert gpt
   create partition primary
   format fs=ntfs label="NAS_Storage" quick
   assign letter=H
   exit
   ```
2. **Optimización de Caché y Control de Flujo (QoS):**
   * Habilitación de la caché de escritura en el controlador del disco virtual en Windows.
   * Aplicación de políticas de calidad de servicio (**NetQoS**) mediante PowerShell para limitar la tasa de descarga a la capacidad sostenida de escritura aleatoria del HDD (8 MB/s), eliminando por completo los *timeouts* de red:
   ```powershell
   New-NetQosPolicy -Name "ThrottleInstaller" -AppPathNameMatchCondition "Launcher.exe" -ThrottleRateActionBitsPerSecond 67108864
   ```

## 🤖 Implementación de IA y Automatizaciones (Pendiente)

Esta sección detalla las integraciones de inteligencia artificial y los flujos automatizados que quedan por definir y desarrollar en el proyecto:

### 🧠 Inteligencia Artificial (IA)
- [ ] **Definición de funcionalidades:** Establecer los casos de uso concretos (ej. clasificación, análisis de datos, generación de texto o asistencia inteligente).
- [ ] **Selección de modelo / API:** Elegir el proveedor más adecuado (ej. Google Gemini, OpenAI, Anthropic o modelos locales) y configurar la `API_KEY` en el archivo `.env`.
- [ ] **Ingeniería de Prompts y contexto:** Diseñar las instrucciones del sistema (*system prompts*) y asegurar formatos de salida estructurados (ej. JSON) para que la app pueda procesarlos.

### ⚙️ Automatizaciones
- [ ] **Mapeo de flujos de trabajo (*Workflows*):** Definir qué eventos o disparadores (*triggers*) iniciarán cada proceso automático y qué acciones ejecutarán.
- [ ] **Herramientas / Motor de automatización:** Decidir si se implementará mediante código propio (cron jobs, webhooks, colas de tareas) o plataformas externas (ej. n8n, Make, Zapier).
- [ ] **Conexión con servicios externos:** Configurar los *webhooks* y credenciales necesarias para conectar con APIs de terceros (correos, bases de datos, notificaciones, CRM, etc.).

### 🛡️ Transversal (Control y Seguridad)
- [ ] **Manejo de errores y reintentos:** Implementar registros (*logs*), alertas de fallo y políticas de reintento si una automatización o llamada a la IA falla.
- [ ] **Límites y costes:** Establecer controles de consumo (*rate limits*) para evitar ejecuciones en bucle o gastos inesperados en las APIs.


