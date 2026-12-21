// TURBO GCP Proxy: recibe websocket en Cloud Run (dominio *.run.app)
// y lo pasa tal cual a tu servidor (OVH / CloudCone).
//
// Variables de entorno:
//
//	TARGET_HOST    IP o dominio de tu servidor (obligatoria)
//	DHOST          alias de TARGET_HOST (variable del paquete original)
//	BACKEND_PORT   puerto websocket de tu servidor (defecto 8880)
//	DPORT          alias de BACKEND_PORT (original: 22 = SSH directo,
//	               puente crudo tras el upgrade; 8880 = WebSocket XRAYPRO)
//	SSH_PORT       puerto para /ssh y cualquier otra ruta (defecto BACKEND_PORT)
//	VLESS_PORT     puerto para /vless     (defecto BACKEND_PORT)
//	VMESS_PORT     puerto para /vmess     (defecto BACKEND_PORT)
//	TROJAN_PORT    puerto para /trojan-ws (defecto BACKEND_PORT)
//	SS_PORT        puerto para /ss-ws     (defecto BACKEND_PORT)
//	PATH_PREFIX    prefijo secreto opcional, ej. /turbo123
//	               (las rutas quedan /turbo123/vless, etc.)
//	PORT           puerto de escucha (Cloud Run lo pone solo, defecto 8080)
package main

import (
	"bufio"
	"crypto/sha1"
	"encoding/base64"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strings"
	"time"
)

func env(key, def string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return def
}

var (
	targetHost = env("TARGET_HOST", env("DHOST", ""))
	backend    = env("BACKEND_PORT", env("DPORT", "8880"))
	// DPORT=22 (ajuste original) = SSH directo: puente crudo, sin
	// mandar upgrade HTTP al puerto SSH. Otro puerto = WebSocket.
	rawBackend = env("RAW_BACKEND", "") == "1" ||
		(os.Getenv("BACKEND_PORT") == "" && env("DPORT", "") == "22")
	pathPrefix = strings.TrimSuffix(env("PATH_PREFIX", ""), "/")
	routePorts = map[string]string{}
)

func init() {
	routePorts["/ssh"] = env("SSH_PORT", backend)
	routePorts["/vless"] = env("VLESS_PORT", backend)
	routePorts["/vmess"] = env("VMESS_PORT", backend)
	routePorts["/trojan-ws"] = env("TROJAN_PORT", backend)
	routePorts["/ss-ws"] = env("SS_PORT", backend)
}

// puertoPara devuelve el puerto del servidor según la ruta pedida.
// Cualquier ruta desconocida va al puerto SSH (así el payload
// GET /[path] con el código que sea también llega).
func puertoPara(path string) (string, bool) {
	if pathPrefix != "" {
		if path != pathPrefix && !strings.HasPrefix(path, pathPrefix+"/") {
			return "", false
		}
		path = strings.TrimPrefix(path, pathPrefix)
		if path == "" {
			path = "/ssh"
		}
	}
	for ruta, puerto := range routePorts {
		if path == ruta || strings.HasPrefix(path, ruta+"/") || strings.HasPrefix(path, ruta+"?") {
			return puerto, true
		}
	}
	return routePorts["/ssh"], true
}

func handler(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path == "/" || r.URL.Path == "/health" {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		fmt.Fprintln(w, "TURBO GCP Proxy activo")
		return
	}
	if targetHost == "" {
		http.Error(w, "Falta TARGET_HOST", http.StatusServiceUnavailable)
		return
	}
	puerto, ok := puertoPara(r.URL.Path)
	if !ok {
		http.NotFound(w, r)
		return
	}
	if !strings.EqualFold(r.Header.Get("Upgrade"), "websocket") {
		http.Error(w, "Se requiere websocket", http.StatusUpgradeRequired)
		return
	}

	// Conectar con tu servidor.
	destino := net.JoinHostPort(targetHost, puerto)
	backendConn, err := net.DialTimeout("tcp", destino, 15*time.Second)
	if err != nil {
		log.Printf("sin conexion a %s: %v", destino, err)
		http.Error(w, "Servidor no alcanzable", http.StatusBadGateway)
		return
	}
	defer backendConn.Close()

	if rawBackend {
		// SSH directo (DPORT=22): contestar 101 al cliente y puentear
		// crudo contra el SSH, como hacía el contenedor original.
		wsKey := strings.TrimSpace(r.Header.Get("Sec-WebSocket-Key"))
		if wsKey == "" {
			wsKey = "dGhlIHNhbXBsZSBub25jZQ=="
		}
		hijacker, ok := w.(http.Hijacker)
		if !ok {
			http.Error(w, "Upgrade no soportado", http.StatusInternalServerError)
			return
		}
		clientConn, clientBuf, err := hijacker.Hijack()
		if err != nil {
			return
		}
		defer clientConn.Close()
		suma := sha1.Sum([]byte(wsKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))
		accept := base64.StdEncoding.EncodeToString(suma[:])
		respuesta := "HTTP/1.1 101 Switching Protocols\r\n" +
			"Connection: Upgrade\r\n" +
			"Upgrade: websocket\r\n" +
			"Sec-WebSocket-Accept: " + accept + "\r\n" +
			"\r\n"
		if _, err := io.WriteString(clientConn, respuesta); err != nil {
			return
		}
		log.Printf("websocket %s -> %s establecido (SSH directo)", r.URL.Path, destino)
		if clientBuf.Reader.Buffered() > 0 {
			if _, err := io.CopyN(backendConn, clientBuf, int64(clientBuf.Reader.Buffered())); err != nil {
				return
			}
		}
		done := make(chan struct{}, 2)
		go func() { io.Copy(backendConn, clientConn); done <- struct{}{} }()
		go func() { io.Copy(clientConn, backendConn); done <- struct{}{} }()
		<-done
		return
	}

	// Pedir el upgrade a tu servidor con una petición limpia.
	// NO se copia la respuesta cruda del servidor al cliente: el
	// ws_proxy de XRAYPRO responde 101 sin Sec-WebSocket-Accept y el
	// frente de Cloud Run rechaza ese upgrade inválido con
	// "HTTP/1.0 400 Bad Request". Aquí se consume la respuesta del
	// servidor y se le contesta al cliente un 101 correcto.
	wsKey := strings.TrimSpace(r.Header.Get("Sec-WebSocket-Key"))
	if wsKey == "" {
		wsKey = "dGhlIHNhbXBsZSBub25jZQ=="
	}
	ruta := r.URL.RequestURI()
	if ruta == "" {
		ruta = "/"
	}
	peticion := "GET " + ruta + " HTTP/1.1\r\n" +
		"Host: " + destino + "\r\n" +
		"Connection: Upgrade\r\n" +
		"Upgrade: websocket\r\n" +
		"Sec-WebSocket-Key: " + wsKey + "\r\n" +
		"Sec-WebSocket-Version: 13\r\n" +
		"\r\n"
	backendConn.SetDeadline(time.Now().Add(15 * time.Second))
	if _, err := io.WriteString(backendConn, peticion); err != nil {
		log.Printf("error al enviar a %s: %v", destino, err)
		http.Error(w, "Error al enviar al servidor", http.StatusBadGateway)
		return
	}

	// Leer y consumir las cabeceras de respuesta del servidor.
	// Lo que venga pegado tras las cabeceras (ej. el banner SSH)
	// se guarda y se le pasa al cliente, no se pierde.
	backendBuf := bufio.NewReader(backendConn)
	estado, err := backendBuf.ReadString('\n')
	if err != nil {
		log.Printf("sin respuesta de %s: %v", destino, err)
		http.Error(w, "Servidor no responde", http.StatusBadGateway)
		return
	}
	estado = strings.TrimSpace(estado)
	for {
		linea, err := backendBuf.ReadString('\n')
		if err != nil {
			log.Printf("respuesta cortada de %s: %v", destino, err)
			http.Error(w, "Servidor no responde", http.StatusBadGateway)
			return
		}
		if linea == "\r\n" || linea == "\n" {
			break
		}
	}
	if !strings.Contains(estado, " 101 ") && !strings.Contains(estado, " 200 ") {
		log.Printf("servidor %s rechazo el upgrade: %s", destino, estado)
		http.Error(w, "El servidor rechazo la conexion", http.StatusBadGateway)
		return
	}
	backendConn.SetDeadline(time.Time{})

	// Tomar el control de la conexión del cliente.
	hijacker, ok := w.(http.Hijacker)
	if !ok {
		http.Error(w, "Upgrade no soportado", http.StatusInternalServerError)
		return
	}
	clientConn, clientBuf, err := hijacker.Hijack()
	if err != nil {
		return
	}
	defer clientConn.Close()

	// Responder 101 correcto, con el Sec-WebSocket-Accept calculado
	// desde la llave que mandó el cliente.
	suma := sha1.Sum([]byte(wsKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))
	accept := base64.StdEncoding.EncodeToString(suma[:])
	respuesta := "HTTP/1.1 101 Switching Protocols\r\n" +
		"Connection: Upgrade\r\n" +
		"Upgrade: websocket\r\n" +
		"Sec-WebSocket-Accept: " + accept + "\r\n" +
		"\r\n"
	if _, err := io.WriteString(clientConn, respuesta); err != nil {
		return
	}
	log.Printf("websocket %s -> %s establecido (%s)", ruta, destino, estado)

	// Lo que el cliente ya haya mandado en el búfer va primero.
	if clientBuf.Reader.Buffered() > 0 {
		if _, err := io.CopyN(backendConn, clientBuf, int64(clientBuf.Reader.Buffered())); err != nil {
			return
		}
	}

	done := make(chan struct{}, 2)
	go func() { io.Copy(backendConn, clientConn); done <- struct{}{} }()
	// backendBuf primero: trae los bytes pegados tras las cabeceras.
	go func() { io.Copy(clientConn, backendBuf); done <- struct{}{} }()
	<-done
}

func main() {
	port := env("PORT", "8080")
	if targetHost == "" {
		log.Println("AVISO: falta TARGET_HOST, pon la IP de tu servidor en las variables")
	}
	log.Printf("TURBO GCP Proxy escuchando en :%s -> %s (ssh=%s vless=%s vmess=%s trojan=%s ss=%s)",
		port, targetHost, routePorts["/ssh"], routePorts["/vless"],
		routePorts["/vmess"], routePorts["/trojan-ws"], routePorts["/ss-ws"])
	srv := &http.Server{
		Addr:    ":" + port,
		Handler: http.HandlerFunc(handler),
		// Sin timeouts de lectura/escritura: el websocket vive horas.
		ReadHeaderTimeout: 30 * time.Second,
	}
	log.Fatal(srv.ListenAndServe())
}
