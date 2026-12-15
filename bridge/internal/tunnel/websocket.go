package tunnel

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"time"

	"github.com/coder/websocket"
)

const maxMessage = 64 << 10

var ErrUpgrade = errors.New("WebSocket upgrade failed")

// The existing protocol owns framing. A read can consume part of a binary
// message, and io.ReadFull can span any number of messages or continuations.
func binaryStream(ctx context.Context, ws *websocket.Conn) net.Conn {
	stream := websocket.NetConn(ctx, ws, websocket.MessageBinary)
	// NetConn disables the library default. Reinstate a finite message limit.
	ws.SetReadLimit(maxMessage)
	return stream
}

func dialWebSocket(ctx context.Context, address string) (net.Conn, error) {
	handshake, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	// Use a classic HTTP/1.1 Upgrade even when the edge advertises HTTP/2.
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.Protocols = new(http.Protocols)
	transport.Protocols.SetHTTP1(true)
	transport.MaxResponseHeaderBytes = 16384
	defer transport.CloseIdleConnections()
	client := &http.Client{
		Transport:     transport,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	ws, resp, err := websocket.Dial(handshake, address, &websocket.DialOptions{HTTPClient: client})
	if err != nil {
		if resp != nil {
			if resp.Body != nil {
				resp.Body.Close()
			}
			return nil, ErrUpgrade
		}
		return nil, err
	}
	return binaryStream(ctx, ws), nil
}

// HTTP is a private origin for a TLS-terminating reverse proxy. Both sockets
// enter the same broker as TCP. There is no destination selection or dialing.
func (b *Broker) WebSocketHandler(ctx context.Context) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet || r.URL.EscapedPath() != "/relay" || r.URL.RawQuery != "" || r.URL.ForceQuery {
			http.NotFound(w, r)
			return
		}
		select {
		case b.slots <- struct{}{}:
			defer func() { <-b.slots }()
		default:
			http.Error(w, "busy", http.StatusServiceUnavailable)
			return
		}
		ws, err := websocket.Accept(w, r, nil)
		if err != nil {
			return
		}
		// A hijacked connection outlives the request, including when handed
		// from the phone worker to the Mac worker.
		c := newOriginStream(ctx, ws)
		b.process(ctx, c, "websocket")
	})
}

// Read continuously so control frames (including pong) are handled while the
// Mac is waiting for a phone. The pipe has no queue: at most one chunk is
// read ahead before applying backpressure to the WebSocket.
type originStream struct {
	net.Conn
	reader net.Conn
	cancel context.CancelFunc
	done   chan struct{}
}

func newOriginStream(ctx context.Context, ws *websocket.Conn) *originStream {
	ctx, cancel := context.WithCancel(ctx)
	reader, writer := net.Pipe()
	c := &originStream{binaryStream(ctx, ws), reader, cancel, make(chan struct{})}
	go func() {
		defer close(c.done)
		defer writer.Close()
		_, _ = io.CopyBuffer(writer, c.Conn, make([]byte, 16384))
	}()
	go func() {
		ticker := time.NewTicker(20 * time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-c.done:
				return
			case <-ticker.C:
				ping, stop := context.WithTimeout(ctx, 8*time.Second)
				err := ws.Ping(ping)
				stop()
				if err != nil {
					ws.CloseNow()
					return
				}
			}
		}
	}()
	return c
}

func (c *originStream) Read(buf []byte) (int, error)      { return c.reader.Read(buf) }
func (c *originStream) SetReadDeadline(t time.Time) error { return c.reader.SetReadDeadline(t) }
func (c *originStream) SetDeadline(t time.Time) error {
	if err := c.SetReadDeadline(t); err != nil {
		return err
	}
	return c.SetWriteDeadline(t)
}
func (c *originStream) Close() error {
	c.cancel()
	c.reader.Close()
	return c.Conn.Close()
}
