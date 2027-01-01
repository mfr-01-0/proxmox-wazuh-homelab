# proxmox-wazuh-homelab
Arquitectura de laboratorio doméstico con Proxmox VE, Wazuh SIEM, LXC NAS y Vulhub
# 🖥️ Homelab Infrastructure: Proxmox VE, Wazuh SIEM (Debian 13), LXC NAS & Vulhub Lab

Este repositorio documenta la arquitectura, despliegue, bastionado (*hardening*) y resolución de cuellos de botella de mi laboratorio doméstico de ciberseguridad y sistemas virtualizado sobre **Proxmox VE**.

El entorno combina infraestructura defensiva (**Blue Team** mediante **Wazuh SIEM/XDR** monitorizando el 100 % de los activos) con un laboratorio de pruebas ofensivas (**Red Team / Pentesting** basado en **Vulhub**), optimizado bajo una arquitectura de almacenamiento híbrido.

---

## 🏗️ 1. Arquitectura del Sistema

El servidor anfitrión ejecuta **Proxmox VE (basado en Debian 13 / Trixie)** separando las cargas de trabajo críticas de cómputo del almacenamiento masivo. **Todos los activos (Host, VMs y contenedores LXC) cuentan con `wazuh-agent` instalado** reportando telemetría en tiempo real al servidor central.

```text
+-----------------------------------------------------------------------------+

|                        HOST: Proxmox VE (Debian 13)                         |
|                       [ wazuh-agent + Syscollector ]                        |
|                                                                             |
|  +---------------------------------------+   +---------------------------+  |
|  |       Almacenamiento Rápido (SSD)     |   | Almacenamiento Masivo(HDD)|  |
|  |                                       |   |                           |  |
|  |  +---------------------------------+  |   |  - Punto de Montaje NAS   |  |
|  |  | VM: Wazuh Server (Debian 13)    |  |   |  - Discos Virtuales VHDX  |  |
|  |  | (Indexer + Server + Dashboard)  |  |   |                           |  |
|  |  +---------------------------------+  |   +-------------|-------------+  |
|  |                                       |                 |                |
|  |  +---------------------------------+  |                 |                |
|  |  | LXC: NAS FileServer (Samba/SMB) |--------------------+                |
|  |  | [ wazuh-agent ]                 |  |                                  |
|  |  +---------------------------------+  |                                  |
|  |                                       |                                  |
|  |  +---------------------------------+  |                                  |
|  |  | LXC: Vulhub Pentesting Lab      |  |                                  |
|  |  | (Docker + Entornos Vulnerables) |  |                                  |
|  |  | [ wazuh-agent ]                 |  |                                  |
|  |  +---------------------------------+  |                                  |
|  +---------------------------------------+                                  |
+--------------------------------------|--------------------------------------+
                                       | Red Local (192.168.X.X)
                                       v
+-----------------------------------------------------------------------------+

|                       CLIENTE: Windows Workstation                          |
|  - Unidad de red mapeada (SMB) + Disco Virtual VHDX montado en NTFS         |
|  - Control de ancho de banda (QoS) para cargas pesadas                      |
|  - Máquina atacante / análisis                                              |
+-----------------------------------------------------------------------------+
```

### Especificaciones de Diseño e Inventario
* **Monitorización Integral (`wazuh-agent`):** Cobertura total de visibilidad, detección de intrusiones (HIDS), integridad de archivos (FIM) y escaneo de vulnerabilidades en el nodo Proxmox, las máquinas virtuales y los contenedores LXC.
* **VM Centralizada — Wazuh SIEM (Debian 13):** Máquina virtual dedicada sobre SSD que aloja el *stack* completo de Wazuh (Manager, Indexer y Dashboard) recibiendo eventos y logs de toda la infraestructura.
* **LXC — Laboratorio Vulhub:** Contenedor ligero desplegado sobre SSD con entornos vulnerables preconfigurados para practicar explotación de CVEs reales mientras se analizan las alertas generadas en el SIEM (enfoque *Purple Team*).
* **LXC — Servidor NAS (Samba/SMB):** Contenedor ligero en SSD con un punto de montaje vinculado a un **HDD** de alta capacidad para almacenamiento masivo.

---

## 🛡️ 2. Auditoría de Seguridad y Remediación con Wazuh

Tras desplegar `wazuh-agent` en el host Proxmox, las VMs y los contenedores LXC, el módulo *Vulnerability Detection* reportó en el nodo anfitrión un total de **241 vulnerabilidades** (47 Críticas, 64 Altas, 115 Medias y 15 Bajas).

### Diagnóstico Técnico
* **Análisis de superficie de ataque:** El 100 % de las alertas críticas del nodo se concentraban en librerías internas de **Perl** (`libtemplate-perl`, `perl-base`, `libjson-xs-perl`), componentes esenciales sobre los que corre la API y la interfaz web de Proxmox (`pvedaemon` y `pveproxy`).
* **Riesgo de escalada local:** Se identificaron vulnerabilidades de severidad alta en `rsyslog` y `criu` con potencial de escalada de privilegios o escape de contenedor.
* **Falsos positivos de backports:** Se verificó que los escáneres de paquetes pueden marcar versiones base de Debian 13 Trixie (`+deb13u1`) como vulnerables hasta que se sincronizan los inventarios tras aplicar parches retroportados.

### Acciones de Remediación Aplicadas (Host, VMs y LXCs)
1. **Sincronización de repositorios y parcheo integral en toda la flota:**
   ```bash
   apt update && apt full-upgrade -y
   ```
2. **Recarga de librerías en memoria:** Reinicio controlado de los demonios principales de Proxmox y reinicio de instancias para evitar que procesos activos siguieran ejecutando binarios antiguos:
   ```bash
   systemctl restart pvedaemon pveproxy
   ```
3. **Forzado de inventario en SIEM:** Reinicio de `wazuh-agent` en el nodo e invitados para actualizar la base de datos de paquetes (*Syscollector*) y confirmar la mitigación:
   ```bash
   systemctl restart wazuh-agent
   ```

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

---
**Ejemplo del bot de telegram**
---
🚨 ALERTA DE INFRAESTRUCTURA [proxmox-node-01] 🚨
📅 Fecha: 2027-01-01 00:45:00

Incidencias detectadas:
- 🔴 Servicio caído: wazuh-agent
- ⚠️ Almacenamiento HDD (NAS) al 92% (Umbral: 90%)
- 🔥 Temperatura CPU elevada: 82°C (Umbral: 80°C)


## 🚀 4. Próximos Pasos (Roadmap)
- [ ] Ejecutar escenarios de explotación en el **LXC Vulhub** y documentar las reglas de detección y alertas generadas en **Wazuh SIEM** (*Purple Team*).
- [ ] Aislar el contenedor **Vulhub** en una VLAN dedicada sin acceso al segmento de gestión de Proxmox ni al NAS.
- [ ] Automatizar el montaje del disco virtual `.vhdx` al inicio de sesión en Windows mediante una tarea programada.
