# ProxyNav

Navegador web para iPhone (iOS 17 o posterior) que sale a internet por el proxy que elijas.

## Instalar

Necesitas una Mac con Xcode 16 o posterior.

1. Abre `ProxyNav.xcodeproj`.
2. En el proyecto, target **ProxyNav** › **Signing & Capabilities**: elige tu equipo (sirve un Apple ID gratuito) y cambia `com.ejemplo.proxynav` por un identificador tuyo.
3. Conecta el iPhone, selecciónalo arriba y pulsa ▶.
4. Si iOS lo pide, activa el Modo de desarrollador y confía en tu cuenta en Ajustes › General › VPN y gestión de dispositivos.

Con un Apple ID gratuito la app caduca a los 7 días y hay que volver a instalarla desde Xcode.

## Usar

- Toca el escudo de la barra para añadir, importar, probar o cambiar de proxy.
- Tipos: HTTP, HTTPS (TLS) y SOCKS5, con o sin usuario y contraseña.
- Si el proxy falla, la página no carga: la app no pasa sola a la conexión directa.

## Cómo funciona

WebKit se conecta siempre a un relay dentro de la app (`Red/ProxyRelay.swift`, solo en 127.0.0.1), y este habla con el proxy. Al cambiar de proxy se cortan todas las conexiones. Esto evita fallos conocidos de WebKit: conexiones que se saltan el proxy nuevo, credenciales que no se envían y errores con proxys por TLS.

## Límites

- Solo protege este navegador, no otras apps del iPhone.
- WebRTC está desactivado (podría revelar tu IP), así que las videollamadas web no funcionan.
- No gestiona descargas de archivos.
- No es una herramienta de anonimato: el dueño del proxy ve qué sitios visitas, y los sitios pueden reconocerte por cookies o sesiones.
- Mientras la app está abierta, otra app del mismo iPhone podría usar el puerto local del relay.
