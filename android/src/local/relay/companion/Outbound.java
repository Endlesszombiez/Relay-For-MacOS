package local.relay.companion;

import android.Manifest;
import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.*;
import android.telephony.*;
import java.util.ArrayList;
import java.util.concurrent.*;

/** Started only from the visible activity, for this pairing. */
public final class Outbound extends Service {
    static final String GOOGLE = "com.google.android.apps.messaging";
    private static final String CHANNEL = "relay_messaging";
    private static final int NOTICE = 17;
    private static volatile Outbound current;
    private static final Handler ui = new Handler(Looper.getMainLooper());
    private Link owner;
    private boolean sms;
    private volatile String number, body;
    private long draftUntil;
    private final Runnable expire = () -> clearDraft();
    private final Runnable check = new Runnable() {
        public void run() {
            if (!active()) { stopSelf(); return; }
            ui.postDelayed(this, 5000);
        }
    };

    static boolean enabled() { return current != null; }
    static boolean hasDraft() {
        Outbound service = current;
        return service != null && service.number != null;
    }

    static boolean smsEnabled() {
        Outbound service = current;
        return service != null && service.sms;
    }

    static void disable() {
        Outbound service = current;
        current = null;
        PairingStore.messaging(false);
        if (service != null) ui.post(service::stopSelf);
    }

    private boolean active() {
        return current == this && Session.paired() && owner == Session.link;
    }

    @Override public IBinder onBind(Intent intent) { return null; }

    @Override public int onStartCommand(Intent intent, int flags, int id) {
        if (current != null) return START_NOT_STICKY;
        owner = Session.link;
        if (owner == null || (intent == null && !PairingStore.messaging())) { stopSelf(); return START_NOT_STICKY; }
        sms = intent != null && intent.getBooleanExtra("sms", false) &&
                checkSelfPermission(Manifest.permission.SEND_SMS) == PackageManager.PERMISSION_GRANTED;
        NotificationManager notices = getSystemService(NotificationManager.class);
        notices.createNotificationChannel(new NotificationChannel(CHANNEL, "Mac messaging", NotificationManager.IMPORTANCE_DEFAULT));
        startForeground(NOTICE, notice());
        current = this;
        PairingStore.messaging(true);
        check.run();
        new Thread(this::listen, "Relay commands").start();
        return owner.remembered() ? START_STICKY : START_NOT_STICKY;
    }

    private Notification notice() {
        PendingIntent open = PendingIntent.getActivity(this, 0, new Intent(this, Main.class)
                .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.relay_mark)
                .setContentTitle(number != null ? "Review a draft from your Mac" : "Mac messaging is on")
                .setContentText(number != null ? "Tap to open Relay Companion." :
                        sms ? "Direct SMS enabled. Tap to manage." : "Tap to manage this session.")
                .setOngoing(true).setContentIntent(open).build();
    }

    private void listen() {
        long delay = 3000;
        while (active()) {
            long start = SystemClock.elapsedRealtime();
            try { owner.commands(sms, this::dispatch, this::active); }
            catch (Exception ignored) { /* reconnect the channel, never retry a message */ }
            if (SystemClock.elapsedRealtime() - start > 30000) delay = 3000;
            if (active()) SystemClock.sleep(delay);
            delay = Math.min(30000, delay * 2);
        }
    }

    // Serialize with permission changes, disconnect, notification callbacks and draft review.
    private int dispatch(char route, long expires, String target, String text) {
        FutureTask<Integer> task = new FutureTask<>(() -> {
            if (!active() || System.currentTimeMillis() >= expires) return 2;
            if (route == 'r') return Messages.reply(target, text);
            if (route == 's') return sendSMS(target, text);
            if (route != 'd') return 0;
            if (number != null && SystemClock.elapsedRealtime() < draftUntil) return 3;
            ui.removeCallbacks(expire);
            body = text;
            number = target;
            draftUntil = SystemClock.elapsedRealtime() + 300000;
            ui.postDelayed(expire, 300000);
            getSystemService(NotificationManager.class).notify(NOTICE, notice());
            return 1;
        });
        ui.post(task);
        try { return task.get(8, TimeUnit.SECONDS); }
        catch (Exception e) { task.cancel(false); return 4; }
    }

    private int sendSMS(String target, String text) {
        if (!sms || checkSelfPermission(Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) return 0;
        int sim = SubscriptionManager.getDefaultSmsSubscriptionId();
        if (!SubscriptionManager.isValidSubscriptionId(sim) || sim == SubscriptionManager.DEFAULT_SUBSCRIPTION_ID) return 0;
        SmsManager manager = SmsManager.getSmsManagerForSubscriptionId(sim);
        ArrayList<String> parts = manager.divideMessage(text);
        if (parts.isEmpty() || parts.size() > 10) return 0;
        if (parts.size() == 1) manager.sendTextMessage(target, null, text, null, null);
        else manager.sendMultipartTextMessage(target, null, parts, null, null);
        return 1; // API submission only. Carrier delivery is unknown.
    }

    static void review(Activity activity, boolean open) {
        Outbound service = current;
        if (service == null || service.number == null) return;
        if (open && service.active() && SystemClock.elapsedRealtime() < service.draftUntil) {
            Intent intent = new Intent(Intent.ACTION_SENDTO, Uri.fromParts("smsto", service.number, null))
                    .setPackage(GOOGLE).putExtra("sms_body", service.body);
            try { activity.startActivity(intent); }
            catch (RuntimeException e) {
                Session.status = "Couldn’t open Google Messages. Check that it is installed.";
                return;
            }
        }
        service.clearDraft();
    }

    private void clearDraft() {
        number = body = null;
        ui.removeCallbacks(expire);
        if (current == this) getSystemService(NotificationManager.class).notify(NOTICE, notice());
    }

    @Override public void onDestroy() {
        if (current == this) current = null;
        ui.removeCallbacks(check);
        clearDraft();
        super.onDestroy();
    }
}
