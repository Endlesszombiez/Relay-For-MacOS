package local.relay.companion;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.cert.*;
import java.util.Arrays;
import javax.net.ssl.*;

/** A short-lived connection to the exact certificate scanned on the Mac. */
final class Link {
    private final InetSocketAddress address;
    private final SSLSocketFactory sockets;
    private final byte[] key;

    static Link pair(String qr) throws Exception {
        String[] fields = qr.split("\\|", -1);
        if (fields.length != 4 || !fields[0].equals("relay1")) throw new IOException();
        String[] target = fields[1].split(":", -1);
        if (target.length != 2 || !target[0].matches("[0-9]{1,3}(\\.[0-9]{1,3}){3}")
                || !target[1].matches("[1-9][0-9]{0,4}")) throw new IOException();
        byte[] ipv4 = new byte[4];
        String[] parts = target[0].split("\\.");
        for (int i = 0; i < 4; i++) {
            int octet = Integer.parseInt(parts[i]);
            if (octet > 255) throw new IOException();
            ipv4[i] = (byte)octet;
        }
        InetAddress ip = InetAddress.getByAddress(ipv4);
        if (!ip.isSiteLocalAddress()) throw new IOException();
        return connect(new InetSocketAddress(ip, Integer.parseInt(target[1])), hex(fields[2]), hex(fields[3]));
    }

    static Link connect(InetSocketAddress target, byte[] pin, byte[] invitation) throws Exception {
        SSLContext context = SSLContext.getInstance("TLSv1.3");
        context.init(null, new TrustManager[]{new X509TrustManager() {
            public X509Certificate[] getAcceptedIssuers() { return new X509Certificate[0]; }
            public void checkClientTrusted(X509Certificate[] chain, String auth) throws CertificateException {
                throw new CertificateException();
            }
            public void checkServerTrusted(X509Certificate[] chain, String auth) throws CertificateException {
                if (chain == null || chain.length != 1) throw new CertificateException();
                chain[0].checkValidity();
                try {
                    if (!MessageDigest.isEqual(pin, hash(chain[0].getEncoded()))) throw new CertificateException();
                } catch (GeneralSecurityException e) { throw new CertificateException(); }
            }
        }}, null);
        Link link = new Link(target, context.getSocketFactory());
        try (SSLSocket socket = link.socket()) {
            DataOutputStream out = new DataOutputStream(socket.getOutputStream());
            out.writeByte('P');
            out.write(invitation);
            out.flush();
            new DataInputStream(socket.getInputStream()).readFully(link.key);
        } finally { Arrays.fill(invitation, (byte)0); }
        return link;
    }

    private Link(InetSocketAddress address, SSLSocketFactory sockets) {
        this.address = address;
        this.sockets = sockets;
        this.key = new byte[32];
    }

    private SSLSocket socket() throws IOException {
        SSLSocket socket = (SSLSocket)sockets.createSocket();
        try {
            socket.setEnabledProtocols(new String[]{"TLSv1.3"});
            socket.setSoTimeout(5000);
            socket.connect(address, 3500);
            socket.startHandshake();
            return socket;
        } catch (IOException e) { socket.close(); throw e; }
    }

    void sendTest() throws Exception { transmit('T', null); }

    void send(Preview preview) throws Exception { transmit('M', preview); }

    private void transmit(char command, Preview preview) throws Exception {
        try (SSLSocket socket = socket()) {
            DataOutputStream out = new DataOutputStream(new BufferedOutputStream(socket.getOutputStream()));
            out.writeByte(command);
            out.write(key);
            if (preview != null) preview.write(out);
            out.flush();
            if (socket.getInputStream().read() != 1) throw new IOException();
        }
    }

    static byte[] hash(byte[] bytes) throws GeneralSecurityException {
        return MessageDigest.getInstance("SHA-256").digest(bytes);
    }

    static byte[] hex(String text) throws IOException {
        if (!text.matches("[0-9a-f]{64}")) throw new IOException();
        byte[] bytes = new byte[32];
        for (int i=0; i<32; i++) bytes[i] = (byte)Integer.parseInt(text.substring(i*2, i*2+2),16);
        return bytes;
    }

    static final class Preview {
        final String conversation, title, sender, body;
        final long time;
        final int occurrence;

        Preview(String conversation, String title, String sender, String body, long time, int occurrence) {
            this.conversation = conversation;
            this.title = title;
            this.sender = sender;
            this.body = body;
            this.time = time;
            this.occurrence = occurrence;
        }

        void write(DataOutputStream out) throws Exception {
            byte[] thread = hash(conversation.getBytes(StandardCharsets.UTF_8));
            ByteArrayOutputStream buffer = new ByteArrayOutputStream();
            DataOutputStream identity = new DataOutputStream(buffer);
            identity.write(thread);
            identity.writeLong(time);
            identity.writeInt(occurrence);
            identity.writeUTF(sender);
            identity.writeUTF(body);
            out.write(thread);
            out.write(hash(buffer.toByteArray()));
            out.writeLong(time);
            field(out, title, 512);
            field(out, sender, 512);
            field(out, body, 4096);
        }

        static void field(DataOutputStream out, String value, int limit) throws IOException {
            byte[] bytes = value.getBytes(StandardCharsets.UTF_8);
            int n = Math.min(limit, bytes.length);
            if (n < bytes.length) while (n > 0 && (bytes[n] & 0xc0) == 0x80) n--;
            out.writeShort(n);
            out.write(bytes, 0, n);
        }
    }
}
