package local.relay.companion;

import java.io.*;
import java.net.*;
import java.util.*;

// Runs on the development JVM against a loopback-only test receiver.
public final class TransportCheck {
    public static void main(String[] args) throws Exception {
        checkTestLifecycle();
        String qr = new BufferedReader(new InputStreamReader(System.in)).readLine();
        String[] fields = qr.split("\\|");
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
        Link link = Link.connect(target,Link.hex(fields[2]),Link.hex(fields[3]));
        try {
            Link.connect(target, Link.hex(fields[2]), Link.hex(fields[3]));
            throw new AssertionError("used invitation accepted");
        } catch (IOException expected) {}
        ConnectionTest test = new ConnectionTest(Runnable::run);
        test.start(link::sendTest);
        if (!test.result().startsWith("Mac confirmed")) throw new AssertionError("first test failed");
        for (int i : new int[]{0,0,1}) {
            link.send(new Link.Preview("demo-key","Group","You","Hello 🌎",1700000000000L,i));
        }
        link.send(new Link.Preview("demo-key","Group","Maya","a"+"🌎".repeat(1200),1700000001000L,0));
        test.start(link::sendTest);
        if (!test.result().startsWith("Mac confirmed")) throw new AssertionError("second test failed");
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
