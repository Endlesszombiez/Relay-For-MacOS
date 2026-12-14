package local.relay.companion;

import android.app.Notification;
import android.app.Person;
import android.os.Parcelable;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import java.util.*;

public final class Messages extends NotificationListenerService {
    static volatile boolean connected;

    @Override public void onListenerConnected() { connected = true; }
    @Override public void onListenerDisconnected() {
        connected = false;
        if (Session.enabledAt != 0) Session.enable(false);
    }

    @Override public void onNotificationPosted(StatusBarNotification sbn) {
        if (Session.enabledAt == 0 || !"com.google.android.apps.messaging".equals(sbn.getPackageName())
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
                Session.submit(new Link.Preview(key,title,sender,body,item.getTimestamp(),occurrence));
            }
        } catch (RuntimeException ignored) { Session.status = "An unsupported preview was skipped."; }
    }
}
