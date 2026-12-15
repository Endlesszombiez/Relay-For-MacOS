package local.relay.companion;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import javax.net.ssl.*;

/**
 * A blocking, binary-only RFC 6455 stream for layering the Mac's pinned TLS socket.
 * No extensions, redirects, text, message queue or whole-message allocation.
 */
final class WebSocketStream extends Socket {
    private static final int MAX_MESSAGE = 65536;
    private static final SecureRandom random = new SecureRandom();
    private final SSLSocket outer;
    private final DataInputStream source;
    private final OutputStream sink;
    private final InputStream input = new BinaryInput();
    private final OutputStream output = new BinaryOutput();

    static Socket open(Socket tcp, String host, int port) throws Exception {
        SSLSocketFactory factory = (SSLSocketFactory)SSLSocketFactory.getDefault();
        SSLSocket tls = (SSLSocket)factory.createSocket(tcp, host, port, true);
        try {
            SSLParameters parameters = tls.getSSLParameters();
            parameters.setEndpointIdentificationAlgorithm("HTTPS");
            tls.setSSLParameters(parameters);
            tls.setSoTimeout(10000);
            tls.startHandshake();
            WebSocketStream stream = new WebSocketStream(tls);
            stream.upgrade(host + (port == 443 ? "" : ":" + port));
            return stream;
        } catch (Exception e) {
            tls.close();
            throw e;
        }
    }

    private WebSocketStream(SSLSocket tls) throws IOException {
        outer = tls;
        source = new DataInputStream(new BufferedInputStream(tls.getInputStream(), 8192));
        sink = tls.getOutputStream();
    }

    private void upgrade(String authority) throws Exception {
        byte[] nonce = new byte[16];
        random.nextBytes(nonce);
        String key = Base64.getEncoder().encodeToString(nonce);
        String request = "GET /relay HTTP/1.1\r\nHost: " + authority +
                "\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13" +
                "\r\nSec-WebSocket-Key: " + key + "\r\n\r\n";
        sink.write(request.getBytes(StandardCharsets.US_ASCII));
        sink.flush();

        // Read exactly through the final CRLF. The greeting may already be buffered.
        byte[] header = new byte[16384];
        int n = 0;
        do {
            if (n == header.length) throw new ProtocolException("Upgrade headers too long");
            header[n++] = source.readByte();
        } while (n < 4 || header[n-4] != 13 || header[n-3] != 10 || header[n-2] != 13 || header[n-1] != 10);
        String[] lines = new String(header, 0, n, StandardCharsets.US_ASCII).split("\\r\\n");
        if (!lines[0].matches("HTTP/1[.]1 101( .*)?")) throw new ProtocolException("WebSocket upgrade declined");
        Map<String,String> fields = new TreeMap<>(String.CASE_INSENSITIVE_ORDER);
        for (int i=1; i<lines.length; i++) {
            int colon = lines[i].indexOf(':');
            if (colon < 1) throw new ProtocolException();
            String name = lines[i].substring(0,colon);
            String value = lines[i].substring(colon+1).trim();
            fields.merge(name, value, (a,b) -> a + "," + b);
        }
        String expected = Base64.getEncoder().encodeToString(MessageDigest.getInstance("SHA-1")
                .digest((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").getBytes(StandardCharsets.US_ASCII)));
        boolean upgrade = false;
        for (String token : fields.getOrDefault("Connection","").split(","))
            if ("upgrade".equalsIgnoreCase(token.trim())) upgrade = true;
        if (!upgrade || !"websocket".equalsIgnoreCase(fields.get("Upgrade")) ||
                !expected.equals(fields.get("Sec-WebSocket-Accept")) ||
                fields.containsKey("Sec-WebSocket-Extensions") || fields.containsKey("Sec-WebSocket-Protocol"))
            throw new ProtocolException("Invalid WebSocket upgrade");
    }

    // Client frames must always have a fresh unpredictable mask. Serialize pongs
    // with application writes, without modifying the TLS provider's buffer.
    private synchronized void frame(int opcode, byte[] data, int offset, int count) throws IOException {
        byte[] mask = new byte[4];
        random.nextBytes(mask);
        int head = count < 126 ? 2 : 4;
        byte[] bytes = new byte[head + 4 + count];
        bytes[0] = (byte)(0x80 | opcode);
        bytes[1] = (byte)(0x80 | (count < 126 ? count : 126));
        if (head == 4) {
            bytes[2] = (byte)(count >>> 8);
            bytes[3] = (byte)count;
        }
        System.arraycopy(mask,0,bytes,head,4);
        for (int i=0; i<count; i++) bytes[head+4+i] = (byte)(data[offset+i] ^ mask[i & 3]);
        sink.write(bytes);
        sink.flush();
    }

    private final class BinaryOutput extends OutputStream {
        @Override public void write(int value) throws IOException { write(new byte[]{(byte)value}); }
        @Override public void write(byte[] data, int offset, int count) throws IOException {
            if (offset < 0 || count < 0 || offset > data.length-count) throw new IndexOutOfBoundsException();
            while (count > 0) {
                int size = Math.min(count,16384);
                frame(2,data,offset,size);
                offset += size;
                count -= size;
            }
        }
    }

    private final class BinaryInput extends InputStream {
        private int remaining, total;
        private boolean fragmented, ended;
        private final byte[] single = new byte[1];

        @Override public int read() throws IOException {
            return read(single,0,1) < 0 ? -1 : single[0] & 255;
        }

        @Override public int read(byte[] data, int offset, int count) throws IOException {
            if (offset < 0 || count < 0 || offset > data.length-count) throw new IndexOutOfBoundsException();
            if (count == 0) return 0;
            while (remaining == 0) {
                if (ended) return -1;
                int first = source.readUnsignedByte(), length = source.readUnsignedByte();
                boolean fin = (first & 128) != 0;
                int op = first & 15;
                if ((first & 112) != 0 || length >= 128) throw new ProtocolException();
                if (op >= 8) {
                    if (!fin || length > 125 || op > 10 || (op == 8 && length == 1)) throw new ProtocolException();
                    byte[] control = new byte[length];
                    source.readFully(control);
                    if (op == 8) {
                        ended = true;
                        frame(8, new byte[0],0,0);
                    } else if (op == 9) frame(10,control,0,length);
                    continue;
                }
                if (op != (fragmented ? 0 : 2)) throw new ProtocolException("Expected binary stream");
                if (length == 126) {
                    length = source.readUnsignedShort();
                    if (length < 126) throw new ProtocolException();
                } else if (length == 127) {
                    if (source.readLong() != MAX_MESSAGE) throw new ProtocolException("Invalid message size");
                    length = MAX_MESSAGE;
                }
                if (!fragmented) total = 0;
                total += length;
                if (total > MAX_MESSAGE) throw new ProtocolException("WebSocket message too large");
                fragmented = !fin;
                remaining = length;
            }
            int n = source.read(data,offset,Math.min(remaining,count));
            if (n < 0) throw new EOFException();
            remaining -= n;
            return n;
        }
    }

    @Override public InputStream getInputStream() { return input; }
    @Override public OutputStream getOutputStream() { return output; }
    @Override public InetAddress getInetAddress() { return outer.getInetAddress(); }
    @Override public int getPort() { return outer.getPort(); }
    @Override public SocketAddress getRemoteSocketAddress() { return outer.getRemoteSocketAddress(); }
    @Override public boolean isConnected() { return outer.isConnected(); }
    @Override public boolean isClosed() { return outer.isClosed(); }
    @Override public void setSoTimeout(int millis) throws SocketException { outer.setSoTimeout(millis); }
    @Override public int getSoTimeout() throws SocketException { return outer.getSoTimeout(); }
    @Override public void close() throws IOException { outer.close(); }
}
