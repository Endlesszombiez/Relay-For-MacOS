package local.relay.companion;

import android.app.Notification;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.Icon;
import java.io.ByteArrayOutputStream;
import android.app.RemoteInput;
import android.content.Intent;
import android.os.Bundle;
import android.app.Person;
import android.os.Parcelable;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import java.util.*;

public final class Messages extends NotificationListenerService {
    static volatile boolean connected;

    private static Messages listener;
    private static final Map<String,Reply> replies = new LinkedHashMap<>();

    private static final class Reply {
        final String token = UUID.randomUUID().toString();
        final String key, shortcut;
        final long posted;
        final Notification.Action action;
        Reply(StatusBarNotification sbn, Notification.Action action) {
            key = sbn.getKey();
            posted = sbn.getPostTime();
            shortcut = sbn.getNotification().getShortcutId();
            this.action = action;
        }
    }

    static void clear() { synchronized (replies) { replies.clear(); } }

    private static Notification.Action action(Notification n) {
        if (n.actions == null) return null;
        for (Notification.Action a : n.actions) {
            if (a == null || a.actionIntent == null || !Outbound.GOOGLE.equals(a.actionIntent.getCreatorPackage())
                    || !android.os.Process.myUserHandle().equals(a.actionIntent.getCreatorUserHandle())
                    || a.getSemanticAction() != Notification.Action.SEMANTIC_ACTION_REPLY
                    || (android.os.Build.VERSION.SDK_INT >= 31 && (a.isAuthenticationRequired() || a.actionIntent.isImmutable()))) continue;
            RemoteInput[] inputs = a.getRemoteInputs();
            if (inputs != null && inputs.length == 1 && inputs[0].getAllowFreeFormInput()) return a;
        }
        return null;
    }

    static int reply(String token, String text) throws Exception {
        if (!connected || Session.enabledAt == 0 || listener == null) return 2;
        Reply reply;
        synchronized (replies) { reply = replies.remove(token); }
        if (reply == null) return 2;
        StatusBarNotification[] active = listener.getActiveNotifications(new String[]{reply.key});
        if (active == null || active.length != 1) return 2;
        StatusBarNotification sbn = active[0];
        Notification.Action a = action(sbn.getNotification());
        if (a == null || !Outbound.GOOGLE.equals(sbn.getPackageName()) ||
                !android.os.Process.myUserHandle().equals(sbn.getUser()) || sbn.getPostTime() != reply.posted ||
                !Objects.equals(sbn.getNotification().getShortcutId(), reply.shortcut) ||
                !reply.action.actionIntent.equals(a.actionIntent)) return 2;
        Bundle results = new Bundle();
        results.putCharSequence(a.getRemoteInputs()[0].getResultKey(), text);
        Intent fill = new Intent();
        RemoteInput.addResultsToIntent(a.getRemoteInputs(), fill, results);
        a.actionIntent.send(listener, 0, fill);
        return 1;
    }

    @Override public void onNotificationRemoved(StatusBarNotification sbn) {
        synchronized (replies) { replies.values().removeIf(r -> r.key.equals(sbn.getKey())); }
    }

    @Override public void onListenerConnected() { listener = this; connected = true; }
    @Override public void onListenerDisconnected() {
        connected = false;
        listener = null;
        clear();
        if (Session.enabledAt != 0) Session.enable(false);
    }

    // Never open a URI supplied in a notification or query the address book.
    private byte[] thumbnail(Icon icon) {
        if (icon == null || (icon.getType() != Icon.TYPE_BITMAP && icon.getType() != Icon.TYPE_ADAPTIVE_BITMAP)) return null;
        try {
            Drawable d = icon.loadDrawable(this);
            if (d == null) return null;
            Bitmap b = Bitmap.createBitmap(80, 80, Bitmap.Config.ARGB_8888);
            d.setBounds(0, 0, 80, 80);
            d.draw(new Canvas(b));
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            if (b.compress(Bitmap.CompressFormat.JPEG, 82, bytes) && bytes.size() <= 12288) return bytes.toByteArray();
        } catch (RuntimeException ignored) {}
        return null;
    }

    @Override public void onNotificationPosted(StatusBarNotification sbn) {
        onNotificationRemoved(sbn);
        if (Session.enabledAt == 0 || !Outbound.GOOGLE.equals(sbn.getPackageName())
                || !android.os.Process.myUserHandle().equals(sbn.getUser()) || !Session.paired()) return;
        Notification n = sbn.getNotification();
        if ((n.flags & Notification.FLAG_GROUP_SUMMARY) != 0 || !Notification.CATEGORY_MESSAGE.equals(n.category)
                || n.extras == null) return;
        try {
            Parcelable[] items = n.extras.getParcelableArray(Notification.EXTRA_MESSAGES);
            if (items == null || items.length == 0 || items.length > 100) return;
            String shortcut = n.getShortcutId();
            String key = shortcut == null || shortcut.isEmpty() ? "notification:" + sbn.getKey() : "shortcut:" + shortcut;
            CharSequence group = n.extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE);
            Notification.Action replyAction = action(n);
            Reply reply = replyAction == null ? null : new Reply(sbn, replyAction);
            Map<String,Integer> occurrences = new HashMap<>();
            for (Notification.MessagingStyle.Message item : Notification.MessagingStyle.Message.getMessagesFromBundleArray(items)) {
                Person from = item.getSenderPerson();
                if (from == null || from.getName() == null || item.getText() == null
                        || item.getTimestamp() < Session.enabledAt) continue;
                String sender = from.getName().toString();
                String title = group == null || group.length()==0 ? sender : group.toString();
                String body = item.getText().toString();
                if (body.trim().isEmpty() || title.trim().isEmpty()) continue;
                if (sender.length()>512) sender=sender.substring(0,512);
                if (title.length()>512) title=title.substring(0,512);
                if (body.length()>4096) body=body.substring(0,4096);
                String token = item.getTimestamp() + "/" + sender.length() + "/" + sender + body;
                int occurrence = occurrences.getOrDefault(token,0);
                occurrences.put(token,occurrence+1);
                Link.Preview preview = new Link.Preview(key,title,sender,body,item.getTimestamp(),occurrence);
                String uri = from.getUri();
                if (uri != null && uri.startsWith("tel:")) preview.contact = android.net.Uri.parse(uri).getSchemeSpecificPart();
                else if (from.getKey() != null && !from.getKey().isEmpty()) preview.contact = "key:" + from.getKey();
                else if (uri != null && !uri.isEmpty()) preview.contact = "uri:" + uri;
                if (group == null || group.length() == 0) {
                    preview.photo = thumbnail(from.getIcon() != null ? from.getIcon() : n.getLargeIcon());
                }
                if (reply != null) {
                    synchronized (replies) {
                        if (replies.size() >= 100) replies.remove(replies.keySet().iterator().next());
                        replies.put(reply.token, reply);
                    }
                    preview.token = reply.token;
                }
                Session.submit(preview);
            }
        } catch (RuntimeException ignored) { Session.status = "An unsupported preview was skipped."; }
    }
}
