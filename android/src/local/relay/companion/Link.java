package local.relay.companion;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.security.cert.*;
import java.util.Arrays;
import javax.net.ssl.*;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;

/** TLS pinned to the scanned certificate or, for renewable pairings, its public key. */
final class Link {
    private final InetSocketAddress address;
    private final SSLSocketFactory sockets;
    private final byte[] key;
    private final byte[] room, access;
    private final boolean webSocket;
    private String identity;

    static Link pair(String qr) throws Exception {
        return parse(qr,false);
    }

    static Link restore(String record) throws Exception {
        return parse(record,true);
    }

    boolean remembered() { return identity != null; }

    String record() {
        if (identity == null) return null;
        StringBuilder out = new StringBuilder(identity);
        for (byte b : key) out.append(String.format(java.util.Locale.ROOT, "%02x", b & 255));
        return out.toString();
    }

    private static Link parse(String qr, boolean restore) throws Exception {
        boolean remember = qr.startsWith("relay3|") || qr.startsWith("relay4|");
        if (restore && !remember) throw new IOException();
        String prefix = remember ? qr.substring(0, qr.lastIndexOf('|') + 1) : null;
        String[] fields = qr.split("\\|", -1);
        if (fields.length == 6 && (fields[0].equals("relay2") || fields[0].equals("relay4"))) {
            boolean wss = fields[1].startsWith("wss://");
            String destination = fields[1];
            if (wss) {
                if (destination.length() < 13 || !destination.endsWith("/relay")) throw new IOException();
                destination = destination.substring(6, destination.length()-6);
                if (!destination.contains(":")) destination += ":443";
            }
            if (!destination.matches("[a-zA-Z0-9][a-zA-Z0-9.-]{0,150}:[1-9][0-9]{0,4}")) throw new IOException();
            String[] server = destination.split(":");
            int port = Integer.parseInt(server[1]);
            if (port > 65535) throw new IOException();
            return connect(InetSocketAddress.createUnresolved(server[0], port),
                    hex(fields[4]), hex(fields[5]), hex(fields[2]), hex(fields[3]), wss, prefix, restore);
        }
        if (fields.length != 4 || !(fields[0].equals("relay1") || fields[0].equals("relay3"))) throw new IOException();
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
        return connect(new InetSocketAddress(ip, Integer.parseInt(target[1])), hex(fields[2]), hex(fields[3]), null, null, false, prefix, restore);
    }

    static Link connect(InetSocketAddress target, byte[] pin, byte[] invitation) throws Exception {
        return connect(target, pin, invitation, null, null, false, null, false);
    }

    private static Link connect(InetSocketAddress target, byte[] pin, byte[] invitation,
                                byte[] room, byte[] access, boolean webSocket, String prefix, boolean restore) throws Exception {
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
                    if (!MessageDigest.isEqual(pin, hash(prefix == null ? chain[0].getEncoded() : chain[0].getPublicKey().getEncoded()))) throw new CertificateException();
                } catch (GeneralSecurityException e) { throw new CertificateException(); }
            }
        }}, null);
        Link link = new Link(target, context.getSocketFactory(), room, access, webSocket);
        link.identity = prefix;
        if (restore) {
            System.arraycopy(invitation, 0, link.key, 0, 32);
            Arrays.fill(invitation, (byte)0);
            return link;
        }
        try (SSLSocket socket = link.socket()) {
            DataOutputStream out = new DataOutputStream(socket.getOutputStream());
            out.writeByte('P');
            out.write(invitation);
            out.flush();
            new DataInputStream(socket.getInputStream()).readFully(link.key);
        } finally { Arrays.fill(invitation, (byte)0); }
        return link;
    }

    private Link(InetSocketAddress address, SSLSocketFactory sockets, byte[] room, byte[] access, boolean webSocket) {
        this.webSocket = webSocket;
        this.room = room;
        this.access = access;
        this.address = address;
        this.sockets = sockets;
        this.key = new byte[32];
    }

    private SSLSocket socket() throws Exception {
        Socket raw = new Socket();
        try {
            raw.setSoTimeout(7000);
            InetSocketAddress target = address.isUnresolved()
                    ? new InetSocketAddress(address.getHostString(), address.getPort()) : address;
            raw.connect(target, 5000);
            if (webSocket) raw = WebSocketStream.open(raw, address.getHostString(), address.getPort());
            if (room != null) {
                byte[] nonce = new byte[32];
                new DataInputStream(raw.getInputStream()).readFully(nonce);
                Mac mac = Mac.getInstance("HmacSHA256");
                mac.init(new SecretKeySpec(access, "HmacSHA256"));
                mac.update((byte)'P');
                mac.update(room);
                DataOutputStream proof = new DataOutputStream(new BufferedOutputStream(raw.getOutputStream()));
                proof.writeByte('P');
                proof.write(room);
                proof.write(mac.doFinal(nonce));
                proof.flush();
                if (raw.getInputStream().read() != 1) throw new IOException();
            }
            SSLSocket socket = (SSLSocket)sockets.createSocket(raw, target.getHostString(), target.getPort(), true);
            socket.setEnabledProtocols(new String[]{"TLSv1.3"});
            socket.setSoTimeout(7000);
            socket.startHandshake();
            return socket;
        } catch (Exception e) { raw.close(); throw e; }
    }

    private void authenticate(char op, DataOutputStream out, DataInputStream in) throws Exception {
        out.writeByte(op);
        if (identity == null) {
            out.write(key);
            return;
        }
        out.flush();
        byte[] challenge = new byte[32];
        in.readFully(challenge);
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(key, "HmacSHA256"));
        mac.update((byte)op);
        out.write(mac.doFinal(challenge));
    }

    interface Handler {
        int perform(char route, long expires, String target, String text);
    }

    void commands(boolean sms, Handler handler, java.util.function.BooleanSupplier active) throws Exception {
        try (SSLSocket socket = socket()) {
            socket.setSoTimeout(25000);
            DataOutputStream out = new DataOutputStream(socket.getOutputStream());
            DataInputStream in = new DataInputStream(socket.getInputStream());
            authenticate('C', out, in);
            out.writeBoolean(sms);
            out.flush();
            while (active.getAsBoolean()) {
                int op = in.readUnsignedByte();
                int result = 0;
                if (op != 0) {
                    long expires = in.readLong();
                    String target = readField(in, 36);
                    String text = readField(in, 4096);
                    long remaining = expires - System.currentTimeMillis();
                    if (remaining <= 0 || remaining > 30000) result = 2;
                    else if (active.getAsBoolean() && !text.trim().isEmpty() &&
                            (op == 'r' ? target.matches("[a-fA-F0-9-]{36}") :
                            (op == 'd' || (sms && op == 's')) && target.matches("[+]?[0-9]{7,15}")))
                        result = handler.perform((char)op, expires, target, text);
                }
                out.writeByte(result);
                out.flush();
            }
        }
    }

    private static String readField(DataInputStream in, int limit) throws IOException {
        int count = in.readUnsignedShort();
        if (count > limit) throw new IOException();
        byte[] bytes = new byte[count];
        in.readFully(bytes);
        return new String(bytes, StandardCharsets.UTF_8);
    }

    void sendTest() throws Exception { transmit('T', null); }

    boolean send(Preview preview) throws Exception { return transmit('B', preview); }

    private boolean transmit(char command, Preview preview) throws Exception {
        try (SSLSocket socket = socket()) {
            DataOutputStream out = new DataOutputStream(new BufferedOutputStream(socket.getOutputStream()));
            authenticate(command, out, new DataInputStream(socket.getInputStream()));
            if (preview != null) {
                // Only opaque identifiers and time cross the authenticated channel until
                // the Mac approves this sender. Never downgrade if the check fails.
                out.write(hash(preview.conversation.getBytes(StandardCharsets.UTF_8)));
                out.write(Preview.digest(preview.sender));
                out.write(preview.contact == null ? new byte[32] : Preview.digest(preview.contact));
                out.writeLong(preview.time);
                out.flush();
                int decision = socket.getInputStream().read();
                if (decision == 0) return false;
                if (decision != 1) throw new IOException();
                out.writeByte(preview.token == null ? 'M' : 'R');
                preview.write(out);
                if (identity != null) {
                    int size = preview.photo == null ? 0 : preview.photo.length;
                    if (size > 12288) throw new IOException();
                    out.writeShort(size);
                    if (size > 0) out.write(preview.photo);
                }
            }
            out.flush();
            if (socket.getInputStream().read() != 1) throw new IOException();
            return true;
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
        String token, contact;

        static byte[] digest(String value) throws GeneralSecurityException {
            String canonical = java.text.Normalizer.normalize(value.trim(), java.text.Normalizer.Form.NFC)
                    .toLowerCase(java.util.Locale.ROOT);
            String digits = canonical.replaceAll("[ ().\\-\\u00a0\\u202f]", "");
            if (digits.matches("[+]?[0-9]{7,15}")) canonical = digits;
            return hash(canonical.getBytes(StandardCharsets.UTF_8));
        }
        byte[] photo;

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
            if (token != null) out.writeBytes(token);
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
