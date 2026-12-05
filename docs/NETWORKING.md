# NETWORKING — red por dominio

Documento de diseño de la red de Project Genesis (encargo §12). La red la controla el Management OS: los invitados solo ven una interfaz virtual y lo que la política les deja alcanzar. No hay código de red en `services/`: todo este documento es diseño.

No contiene estados de requisito (ver `PROJECT_STATUS.md`). Etiquetas de evidencia: `../research/CONSOLIDATION.md`.

## 1. Propósito

Que cada dominio tenga exactamente la conectividad que necesita y ninguna otra, por IPv4, IPv6 y cualquier ruta alternativa (encargo §12: «no basta con bloquear una única subred»):

- Personal no llega a Work; Gaming no llega a Work ni a Vault; Disposable no llega a la LAN; AI solo a lo que necesita.
- Las credenciales del NAS no se distribuyen a los invitados.
- El anfitrión no expone servicios administrativos innecesarios.

## 2. Responsabilidades y límites

| Hace | No hace |
|---|---|
| Un puente o red aislada por dominio (por instancia en AI y Disposable) | Comunicación entre dominios por IP: los dominios hablan entre sí solo por el broker (vsock, `SECURE_BROKER.md`) |
| Cortafuegos `nftables` en el anfitrión, familia `inet` (IPv4 e IPv6 con las mismas reglas) | Inspeccionar el contenido del tráfico, salvo en el proxy de salida de AI y solo hacia los hosts donde sustituye credenciales |
| DNS por dominio desde el anfitrión | Dar a un invitado acceso a la interfaz de Tailscale |
| Proxy de salida para AI con lista por proyecto | Abrir puertos de entrada desde la LAN hacia los invitados |
| Cortar la red de un dominio en cuarentena | — |

## 3. Topología

```
                  Internet / LAN / NAS
                          │
              wlan0 (MT7925) · tailscale0
                          │
   ┌──────────────── MANAGEMENT OS ─────────────────────────────┐
   │ nftables (inet): forward por defecto DROP; input por        │
   │ defecto DROP                                               │
   │ DNS por puente · proxy de salida AI (espacio de red propio)│
   └─┬──────────┬──────────┬───────────┬────────────┬───────────┘
 br-personal  br-work   br-ai-<n>   br-disp-<n>   (Vault: sin
     │          │          │            │          interfaz)
  Windows     Work      AI n      Disposable n
```

- Cada dominio tiene su propio puente; AI y Disposable, uno por instancia. Así no hay ningún segmento de nivel 2 compartido entre dominios **[INF]**.
- El anfitrión **enruta** entre los puentes y la salida, de modo que todo el tráfico de los invitados atraviesa la cadena `forward` de `nftables` **[DOC]** https://wiki.nftables.org/wiki-nftables/index.php/Netfilter_hooks.
- Antisuplantación de MAC e IP en cada interfaz de invitado: filtros de libvirt (`clean-traffic`) **[DOC]** https://libvirt.org/formatnwfilter.html o reglas equivalentes en la familia `bridge` de nftables.
- **Vault no tiene interfaz de red**: no es una regla del cortafuegos que pueda fallar, es la ausencia del dispositivo en la plantilla (`DOMAIN_MANAGER.md` §4.1).
- **Disposable «sin red»** tampoco tiene interfaz.

## 4. Política por dominio

Clases de destino que usa la política (IPv4 e IPv6):

| Clase | Rangos | Evidencia |
|---|---|---|
| `lan` | 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, fc00::/7 | **[DOC]** RFC 1918 https://www.rfc-editor.org/rfc/rfc1918, RFC 4193 https://www.rfc-editor.org/rfc/rfc4193 |
| `link_local` | 169.254.0.0/16, fe80::/10 | **[DOC]** RFC 3927, RFC 4291 |
| `cgnat_tailscale` | 100.64.0.0/10 y fd7a:115c:a1e0::/48 | **[DOC]** https://tailscale.com/kb/1015/100.x-addresses |
| `multicast` | 224.0.0.0/4, ff00::/8 | **[DOC]** RFC 5771, RFC 4291 |
| `host` | Direcciones del anfitrión en todos sus puentes e interfaces | — |
| `internet` | Todo lo demás | — |

| Dominio | Internet | LAN y NAS | Anfitrión | Tailscale | Otros dominios | DNS |
|---|---|---|---|---|---|---|
| Personal (y perfil «Juego» de la fase 1) | Sí | No | Solo DHCP y DNS del puente | No | No | Resolutor del anfitrión |
| Gaming (fase 2) | Sí | No | Solo DHCP y DNS | No | No | Resolutor del anfitrión |
| Work | Solo la lista de destinos de trabajo (§5) | Solo los destinos de la lista | Solo DHCP y DNS | No | No | Resolutor con lista |
| AI | **No directa**: solo el proxy de salida (§6) | No | Solo el proxy | No | No | No (resuelve el proxy) |
| Disposable «sin red» | — | — | — | — | — | — |
| Disposable «Internet aislado» | Sí, con límite de caudal | No | Solo DHCP y DNS | No | No | Resolutor del anfitrión |
| Vault | — | — | — | — | — | — |

«Internet filtrado» en Personal significa sin acceso a LAN, NAS, anfitrión ni Tailscale. No es un filtro de contenidos; se pueden añadir listas de bloqueo en el resolutor, pero eso es una preferencia, no una frontera de seguridad **[INF]**.

### 4.1 Esbozo de reglas

Ilustrativo, sin probar:

```
table inet genesis {
  set lan4 { type ipv4_addr; flags interval; elements = { 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16, 100.64.0.0/10, 224.0.0.0/4 } }
  set lan6 { type ipv6_addr; flags interval; elements = { fc00::/7, fe80::/10, ff00::/8 } }
  set work_allow4 { type ipv4_addr; flags timeout; }   # lo rellena el resolutor (§5)

  chain input {
    type filter hook input priority 0; policy drop;
    ct state established,related accept
    iifname "br-*" udp dport { 53, 67 } accept      # DNS y DHCP del puente
    iifname "br-*" tcp dport 53 accept
    iifname "br-ai-*" tcp dport 3128 accept         # proxy de salida de AI
    iifname "lo" accept
  }
  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    oifname "tailscale0" drop
    iifname { "br-personal", "br-disp-*" } ip daddr @lan4 drop
    iifname { "br-personal", "br-disp-*" } ip6 daddr @lan6 drop
    iifname { "br-personal", "br-disp-*" } oifname "wlan0" accept
    iifname "br-work" ip daddr @work_allow4 accept
    # br-ai-*: sin regla de forward: solo llegan al proxy (input)
  }
}
```

## 5. Work: lista de destinos

- La lista la mantiene el propietario en el anfitrión, por nombre de dominio y por rango si hace falta.
- El resolutor del puente de Work solo responde a nombres de la lista y añade las IP resueltas a un conjunto de `nftables` con caducidad (`dnsmasq --nftset`) **[DOC]** https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html. El cortafuegos solo deja salir hacia ese conjunto.
- DNS hacia fuera (53, 853) desde Work se bloquea: solo el resolutor del anfitrión **[INF]**.
- DNS sobre HTTPS no se puede bloquear por puerto; aquí no hace falta, porque aunque Work resuelva por su cuenta, solo puede conectar a IP del conjunto **[INF]**.
- Límite: con servicios en CDN compartidas, la IP permitida puede servir también otros dominios **[INF]**.

## 6. Proxy de salida de AI

Diseño basado en el patrón de enmascaramiento de credenciales del sandbox de Claude Code y en Docker Sandboxes (`../research/findings/competitive-and-agents.md` §2.13 y §3.2).

| Aspecto | Diseño | Evidencia |
|---|---|---|
| Dónde corre | Servicio del anfitrión en su propio espacio de red y con el confinamiento de systemd (`DynamicUser`, sin capacidades). Más adelante, en una VM de red propia | **[INF]**; espacios de red **[DOC]** https://man7.org/linux/man-pages/man8/ip-netns.8.html |
| Qué acepta | HTTP `CONNECT` y HTTP desde el puente de esa instancia AI | **[INF]** |
| Lista | Por proyecto (instancia AI), por nombre de host. El SNI del TLS debe coincidir con el `CONNECT` | **[DOC]** https://code.claude.com/docs/en/sandboxing |
| Credenciales | El agente solo tiene un marcador (`GH_TOKEN=<centinela>`). Para `api.github.com` y `github.com`, el proxy termina TLS y sustituye el marcador por un token de 1 hora que acuña Vault en ese momento (`SECURE_BROKER.md` §10.2) | **[DOC]** misma URL; **[INF]** integración |
| Resto de hosts | Túnel sin terminar TLS, solo si están en la lista | **[INF]** |
| Sin salida directa | El puente de AI no tiene regla de `forward`: herramientas que ignoran el proxy (ssh, controladores de bases de datos) no salen | **[DOC]** advertencia de Anthropic, misma URL |
| Registro | Cada conexión con instancia, host y bytes, en la auditoría del anfitrión | **[INF]** |
| Revocación | Quitar un host de la lista o cerrar la instancia corta la salida en el acto | **[INF]** |

Límites que hay que decir (advertencias de la documentación de Anthropic **[DOC]**):

- Con dominios amplios en la lista (por ejemplo `github.com`) un agente puede sacar datos escribiéndolos en un repositorio.
- Sin inspeccionar TLS cabe el *domain fronting*.
- El proxy con terminación TLS y acceso a tokens es un objetivo de alto valor: un fallo en él da tokens de todos los proyectos activos. Por eso los tokens son de 1 hora y de un solo repositorio.

## 7. El anfitrión

| Regla | Detalle |
|---|---|
| Entrada por defecto denegada | En todas las interfaces |
| Desde los puentes de invitados | Solo DHCP, DNS y, en AI, el proxy |
| Desde la LAN | Nada |
| Tailscale | Solo para administración del anfitrión (copias, actualizaciones, acceso de emergencia). Ningún invitado lo alcanza (`oifname tailscale0 drop`) |
| NAS | Solo el proceso de copias del anfitrión, con credenciales de solo añadir (`STORAGE.md` §9) |
| Servicios en escucha | Ninguno en interfaces externas. La administración remota, si existe, solo por Tailscale y con autenticación propia |
| vsock | No es IP: lo controla el broker, no `nftables` |

## 8. Rutas alternativas

| Ruta | Medida |
|---|---|
| IPv6 | Mismas reglas en la familia `inet`; anuncios de router (RA) solo del anfitrión; RA que vengan de invitados se descartan **[INF]** |
| Multicast y mDNS | Bloqueados entre puentes; no se reenvían |
| Enlace local | Bloqueado hacia la LAN; hacia el anfitrión solo DHCP/DNS |
| Tráfico entre invitados por el anfitrión | `forward` entre puentes denegado |
| Túnel DNS | En Work y AI el resolutor solo contesta nombres de la lista |
| Túnel ICMP | ICMP de los invitados limitado a lo necesario (PMTU, eco con límite de ritmo) **[INF]** |
| Adaptadores de red USB | Ningún USB de clase red se asigna a un invitado sin confirmación en el anfitrión **[INF]** |
| Wi-Fi o Ethernet asignados por VFIO a un invitado | No se hace |
| Datos en enlaces o ficheros hacia un Disposable con red | El broker confirma cualquier fichero hacia un Disposable, y los enlaces que salen de Work, AI o Vault (`SECURE_BROKER.md` §7.3, punto 2) |

## 9. Modelo de fallos

| Fallo | Respuesta |
|---|---|
| `nftables` no carga | Los puentes de invitados no se levantan: sin reglas no hay red (falla cerrado) **[INF]** |
| Caída del resolutor de Work | Work sin nombres nuevos; las conexiones abiertas siguen hasta que caduque el conjunto |
| Caída del proxy de AI | AI sin salida; se reinicia; nada sale por otro camino |
| Dominio en cuarentena | Su interfaz se desconecta (enlace abajo) y su puente se vacía (`RECOVERY.md` §6) |
| Wi-Fi no vuelve tras suspender | Responsabilidad del anfitrión; STAB-4 |

## 10. Qué está implementado y qué es diseño

Nada de este documento está implementado. No hay reglas de `nftables`, plantillas de red ni proxy en el repositorio. Lo relacionado que sí existe:

| Pieza | Dónde |
|---|---|
| La regla de que los flujos entre dominios van por el broker | `services/genesis-broker/src/lib.rs` (`decide`) |
| Clases de dominio | `services/genesis-common/src/lib.rs` (`Domain`) |

## 11. Riesgos y cuestiones abiertas

**Riesgos**

| Riesgo | Mitigación |
|---|---|
| Un error en las reglas deja pasar IPv6 o un rango olvidado | Pruebas automáticas desde cada dominio hacia cada clase de destino (§12) |
| Proxy de AI comprometido | Confinamiento; tokens cortos; más adelante, VM de red |
| Juegos que necesitan UPnP o NAT abierto | Sin UPnP por defecto; ver cuestión 2 |
| Listas de Work demasiado amplias | Revisión periódica; registro de destinos usados |

**Cuestiones abiertas**

1. **¿Proxy en el anfitrión o en una VM de red?** La investigación recomienda una net-VM (patrón de Ghaf y Qubes). ARCHITECTURE no la incluye. Empezar en el anfitrión es más simple, pero añade un analizador de TLS a la autoridad. Propuesta: anfitrión confinado en la fase 1 y VM de red cuando existan varios agentes a la vez.
2. **NAT para juegos.** Algunos juegos piden UPnP o NAT-PMP para un «NAT abierto». Abrirlo en el anfitrión es una superficie nueva. Propuesta: no hacerlo; medir si algún juego del propietario lo necesita.
3. **¿Personal debe llegar a la impresora o a la tele de casa?** Hoy la política dice «sin LAN». Si el propietario lo necesita, se añade una excepción por dirección concreta, nunca la LAN entera.
4. **Resolutor de Personal:** ¿el del anfitrión con listas de bloqueo, o uno externo cifrado? Es preferencia del propietario, no seguridad.

## 12. Experimentos que lo validan

`TEST_PLAN.md` no tiene experimentos de aislamiento de red. Se propone añadir:

| Propuesta | Pregunta |
|---|---|
| NET-1 | Desde cada dominio, intentar alcanzar cada clase de destino de §4 por IPv4 e IPv6 (TCP, UDP, ICMP). Resultado esperado: solo lo permitido en la tabla |
| NET-2 | Desde Personal con administrador: suplantar MAC e IP, enviar RA, alcanzar Tailscale y el NAS. Todo rechazado |
| NET-3 | Desde AI: salir sin proxy, *domain fronting* contra un host no permitido, túnel DNS. Todo rechazado y registrado |
| NET-4 | Revocación: quitar un host de la lista de AI con una conexión abierta |

Relacionados que ya existen: SEC-2 (identidad por vsock, que no es IP) y STAB-4 (Wi-Fi tras suspender).

## 13. Requisitos que cubre (`PRODUCT_REQUIREMENTS.md`)

SEC-R1, SEC-R4, SEC-R6, DOM-4, DOM-5, DOM-6, DOM-7, STAB-R4 (Wi-Fi del anfitrión).
