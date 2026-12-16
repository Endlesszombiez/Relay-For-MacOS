package local.relay.companion;

import java.io.*;
import java.net.*;
import java.util.*;
import javax.net.ssl.*;
import java.security.KeyStore;
import java.security.cert.CertificateFactory;

// Runs on the development JVM against a loopback-only test receiver.
public final class TransportCheck {
    public static void main(String[] args) throws Exception {
        checkTestLifecycle();
        BufferedReader input = new BufferedReader(new InputStreamReader(System.in));
        String qr = input.readLine();
        if (qr.startsWith("relay2|wss://") || qr.startsWith("relay4|wss://")) {
            try { Link.pair(qr); throw new AssertionError("untrusted edge accepted"); }
            catch (SSLHandshakeException expected) {}
            byte[] der = Base64.getDecoder().decode(input.readLine());
            KeyStore roots = KeyStore.getInstance(KeyStore.getDefaultType());
            roots.load(null, null);
            roots.setCertificateEntry("loopback",CertificateFactory.getInstance("X.509")
                    .generateCertificate(new ByteArrayInputStream(der)));
            TrustManagerFactory tm = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
            tm.init(roots);
            SSLContext stage = SSLContext.getInstance("TLS");
            stage.init(null,tm.getTrustManagers(),null);
            SSLContext.setDefault(stage);
        }
        String[] fields = qr.split("\\|");
        Link link;
        if (fields[0].equals("relay2") || fields[0].equals("relay4")) {
            for (int index : new int[]{3,4,5}) {
                String[] invalid = fields.clone();
                invalid[index] = "00".repeat(32);
                try { Link.pair(String.join("|", invalid)); throw new AssertionError("bad credential accepted"); }
                catch (IOException expected) {}
            }
            Link initial = Link.pair(qr);
            if (fields[0].equals("relay4")) {
                String record = initial.record();
                if (record == null || record.equals(qr)) throw new AssertionError("bad pairing record");
                if (!"restart".equals(input.readLine())) throw new AssertionError("no restart");
                try {
                    Link.restore(record.substring(0,record.lastIndexOf('|')+1)+"00".repeat(32)).sendTest();
                    throw new AssertionError("wrong pairing accepted");
                } catch (IOException expected) {}
                link = Link.restore(record);
            } else {
                if (initial.record() != null) throw new AssertionError("saved temporary pairing");
                link = initial;
            }
            try { Link.pair(qr); throw new AssertionError("reused invitation accepted"); }
            catch (IOException expected) {}
        } else {
            InetSocketAddress target = new InetSocketAddress("127.0.0.1",Integer.parseInt(fields[1].split(":")[1]));
            try { Link.pair(qr); throw new AssertionError("production accepted loopback"); }
            catch (IOException expected) {}
            try {
                Link.connect(target, new byte[32], Link.hex(fields[3]));
                throw new AssertionError("wrong certificate accepted");
            } catch (IOException expected) {}
            try {
                Link.connect(target, Link.hex(fields[2]), new byte[32]);
                throw new AssertionError("wrong invitation accepted");
            } catch (IOException expected) {}
            link = Link.connect(target,Link.hex(fields[2]),Link.hex(fields[3]));
            try {
                Link.connect(target, Link.hex(fields[2]), Link.hex(fields[3]));
                throw new AssertionError("used invitation accepted");
            } catch (IOException expected) {}
        }
        ConnectionTest test = new ConnectionTest(Runnable::run);
        test.start(link::sendTest);
        if (!test.result().startsWith("Mac confirmed")) throw new AssertionError("first test failed");
        Link.Preview blocked = new Link.Preview("demo-key","Group","Hidden","Must never cross",1700000000000L,0);
        blocked.contact = "+1 (202) 555-0123";
        if (link.send(blocked)) throw new AssertionError("blocked preview reported as sent");
        for (int i : new int[]{0,0,1}) {
            Link.Preview preview = new Link.Preview("demo-key","Group","You","Hello 🌎",1700000000000L,i);
            preview.token = "11111111-1111-1111-1111-111111111111";
            preview.photo = new byte[]{8, 9, 10};
            if (!link.send(preview)) throw new AssertionError("allowed preview rejected");
        }
        link.send(new Link.Preview("demo-key","Group","Maya","a"+"🌎".repeat(1200),1700000001000L,0));
        test.start(link::sendTest);
        if (!test.result().startsWith("Mac confirmed")) throw new AssertionError("second test failed");
        StringBuilder seen = new StringBuilder();
        if (fields[1].startsWith("wss://")) {
            // Simulate losing the result after the phone has acted. The next
            // channel must see only a newly submitted command.
            try {
                link.commands(false, (op, expiry, to, text) -> {
                    if (op != 'd' || !text.equals("Hello 🌎")) throw new AssertionError();
                    throw new UncheckedIOException(new IOException("lost result"));
                }, () -> true);
                throw new AssertionError("expected a broken command stream");
            } catch (UncheckedIOException expected) {}
        }
        link.commands(false, (op, expiry, to, text) -> {
            if (op != 'd' || !text.equals("Hello 🌎") || !to.equals("+12025550123")) throw new AssertionError();
            seen.append(op);
            return 1;
        }, () -> seen.length() < 1);
        link.commands(true, (op, expiry, to, text) -> {
            if (op == 'r' ? !to.equals("11111111-1111-1111-1111-111111111111") : !to.equals("+12025550123"))
                throw new AssertionError();
            seen.append(op);
            return op == 'r' && !fields[0].equals("relay4") ? 2 : 1;
        }, () -> seen.length() < 3);
        if (!seen.toString().equals("dsr")) throw new AssertionError("unexpected commands");
    }

    private static void checkTestLifecycle() {
        ArrayDeque<Runnable> tasks = new ArrayDeque<>();
        ConnectionTest test = new ConnectionTest(tasks::add);
        test.start(() -> { throw new SocketTimeoutException(); });
        test.start(() -> { throw new AssertionError("double tap"); });
        if (!test.pending() || tasks.size() != 1) throw new AssertionError("test was not queued once");
        tasks.remove().run();
        if (test.pending() || !test.result().contains("timed out")) throw new AssertionError("missing timeout");
        test.start(() -> { throw new IOException("private error"); });
        tasks.remove().run();
        if (!test.result().startsWith("No confirmation") || test.result().contains("private error"))
            throw new AssertionError("unredacted or missing failure");
        test.start(() -> { throw new AssertionError("disconnected task ran"); });
        test.reset();
        tasks.remove().run();
        if (test.pending() || !test.result().isEmpty()) throw new AssertionError("stale result");
        test.start(test::reset);
        tasks.remove().run();
        if (!test.result().isEmpty()) throw new AssertionError("late success survived reset");
    }
}
