package local.relay.companion;

import java.util.concurrent.*;
import android.os.SystemClock;

// Only the optional encrypted pairing survives process death. Never persist message data.
final class Session {
    private static final ThreadPoolExecutor queue = new ThreadPoolExecutor(1, 1, 30, TimeUnit.SECONDS,
            new ArrayBlockingQueue<>(40), new ThreadPoolExecutor.AbortPolicy());
    static final ConnectionTest test = new ConnectionTest(Executors.newSingleThreadExecutor());
    static volatile Link link;
    static volatile long enabledAt;
    static volatile String status = "Ready to scan your Mac.";
    static volatile boolean busy;
    private static volatile int generation;
    private static volatile long deadline;

    static void pair(String qr) {
        if (busy || link != null) return;
        busy = true;
        int ticket = ++generation;
        status = "Checking the Mac…";
        queue.execute(() -> {
            try {
                Link candidate = Link.pair(qr);
                synchronized (Session.class) {
                    if (generation != ticket) return;
                    boolean remembered = candidate.remembered();
                    if (remembered) PairingStore.save(candidate);
                    else PairingStore.forget();
                    link = candidate;
                    deadline = remembered ? Long.MAX_VALUE : SystemClock.elapsedRealtime() + TimeUnit.HOURS.toMillis(8);
                    status = remembered ? "Mac remembered. Sharing is off." : "Paired for eight hours. Sharing is off.";
                }
            } catch (Exception e) {
                if (generation == ticket) status = "Couldn’t pair. Check the network and scan a fresh code.";
            } finally { if (generation == ticket) busy = false; }
        });
    }

    static synchronized void restore(Link saved, boolean sharing) {
        deadline = Long.MAX_VALUE;
        link = saved;
        enabledAt = sharing ? System.currentTimeMillis() : 0;
        status = sharing ? "Mac remembered. Sharing new previews." : "Mac remembered. Sharing is off.";
    }

    static synchronized boolean paired() {
        if (link != null && SystemClock.elapsedRealtime() >= deadline) disconnect();
        return link != null;
    }

    static synchronized void disconnect() {
        Outbound.disable();
        PairingStore.forget();
        Messages.clear();
        generation++;
        enabledAt = 0;
        queue.getQueue().clear();
        test.reset();
        link = null;
        busy = false;
        status = "Disconnected. Scan again to reconnect.";
    }

    static synchronized void enable(boolean enabled) {
        Messages.clear();
        generation++;
        queue.getQueue().clear();
        enabledAt = enabled && paired() ? System.currentTimeMillis() : 0;
        PairingStore.sharing(enabledAt != 0);
        status = enabledAt == 0 ? "Sharing paused." : "Waiting for new Google Messages notifications.";
    }

    static synchronized void sendTest() {
        if (!paired()) return;
        Link current = link;
        test.start(current::sendTest);
    }

    static void submit(Link.Preview preview) {
        if (!paired() || enabledAt == 0 || preview.time < enabledAt) return;
        int ticket = generation;
        Link current = link;
        try {
            queue.execute(() -> {
                if (ticket != generation || current == null || !paired()) return;
                try {
                    boolean delivered = current.send(preview);
                    if (ticket == generation) status = delivered ? "Mac received a preview." : "Preview filtered on Mac.";
                } catch (Exception e) {
                    if (ticket == generation) status = "Delivery failed. Check the network and the Mac session. Try a test.";
                }
            });
        } catch (RejectedExecutionException e) { status = "Too many previews. Some were skipped."; }
    }
}
