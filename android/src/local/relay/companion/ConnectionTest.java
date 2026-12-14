package local.relay.companion;

import java.net.SocketTimeoutException;
import java.util.concurrent.Executor;
import java.util.concurrent.RejectedExecutionException;

/** Independent of notification permission, sharing state, and the preview queue. */
final class ConnectionTest {
    interface Send { void run() throws Exception; }
    private final Executor worker;
    private int attempt;
    private volatile boolean pending;
    private volatile String result = "";

    ConnectionTest(Executor worker) { this.worker = worker; }
    boolean pending() { return pending; }
    String result() { return result; }

    synchronized void reset() {
        attempt++;
        pending = false;
        result = "";
    }

    synchronized void start(Send send) {
        if (pending) return;
        int ticket = ++attempt;
        pending = true;
        result = "Waiting for the Mac…";
        try {
            worker.execute(() -> {
                if (!active(ticket)) return;
                long start = System.nanoTime();
                try {
                    send.run();
                    long ms = (System.nanoTime() - start) / 1_000_000L;
                    finish(ticket, "Mac confirmed the test in " + ms + " ms.");
                } catch (SocketTimeoutException timeout) {
                    finish(ticket, "Test timed out. Check the Mac sidebar, then try again.");
                } catch (Exception error) {
                    finish(ticket, "No confirmation. Check the Mac session and network, then retry.");
                }
            });
        } catch (RejectedExecutionException error) {
            finish(ticket, "Test unavailable. Try again.");
        }
    }

    private synchronized boolean active(int ticket) { return ticket == attempt; }

    private synchronized void finish(int ticket, String message) {
        if (ticket != attempt) return;
        result = message;
        pending = false;
    }
}
