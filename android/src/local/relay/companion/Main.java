package local.relay.companion;

import android.app.*;
import android.content.*;
import android.content.pm.PackageManager;
import android.graphics.*;
import android.os.*;
import android.provider.Settings;
import android.view.*;
import android.widget.*;
import android.hardware.Camera;
import com.google.zxing.*;
import com.google.zxing.qrcode.QRCodeReader;
import com.google.zxing.common.HybridBinarizer;
import java.util.*;

public final class Main extends Activity implements SurfaceHolder.Callback {
    private final Handler ui = new Handler(Looper.getMainLooper());
    private Camera camera;
    private boolean scanning;
    private TextView status, testResult;
    private Button pair, test, access, toggle, disconnect, outbound, review, discard;
    private CheckBox sms;
    private static final int TEAL = 0xff00695e;
    private final Runnable refresh = new Runnable() {
        public void run() {
            if (scanning) return;
            boolean paired = Session.paired();
            status.setText(Session.status);
            pair.setEnabled(!paired && !Session.busy);
            test.setEnabled(paired && !Session.test.pending());
            String result = Session.test.result();
            if (!result.contentEquals(testResult.getText())) testResult.setText(result);
            testResult.setVisibility(result.isEmpty() ? View.GONE : View.VISIBLE);
            access.setText(Messages.connected ? "Review notification access" : "Open notification access");
            access.setEnabled(paired || Messages.connected);
            toggle.setEnabled(paired && Messages.connected);
            toggle.setText(Session.enabledAt == 0 ? "Start sharing previews" : "Pause sharing");
            outbound.setEnabled(paired);
            outbound.setText(Outbound.enabled() ? "Stop Mac messaging" : "Allow Mac messaging");
            sms.setEnabled(paired && !Outbound.enabled());
            if (!paired) sms.setChecked(false);
            else if (Outbound.enabled()) sms.setChecked(Outbound.smsEnabled());
            int visibility = Outbound.hasDraft() ? View.VISIBLE : View.GONE;
            review.setVisibility(visibility);
            discard.setVisibility(visibility);
            disconnect.setEnabled(paired || Session.busy);
            ui.postDelayed(this, 500);
        }
    };

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        home();
    }

    private int dp(int n) { return Math.round(n*getResources().getDisplayMetrics().density); }
    private LinearLayout column() {
        LinearLayout col = new LinearLayout(this);
        col.setOrientation(LinearLayout.VERTICAL);
        col.setPadding(dp(22),dp(48),dp(22),dp(48));
        col.setBackgroundColor(0xfff4f9f8);
        return col;
    }
    private TextView text(LinearLayout col,String value,int size,boolean bold) {
        TextView v = new TextView(this);
        v.setText(value);
        v.setTextSize(size);
        v.setTextColor(bold ? TEAL : 0xff253735);
        if (bold) v.setTypeface(Typeface.DEFAULT_BOLD);
        v.setPadding(0,dp(8),0,dp(8));
        col.addView(v);
        return v;
    }
    private Button button(LinearLayout col,String value,View.OnClickListener listener) {
        Button b = new Button(this);
        b.setAllCaps(false);
        b.setText(value);
        b.setOnClickListener(listener);
        col.addView(b);
        return b;
    }

    private void home() {
        scanning = false;
        LinearLayout col = column();
        text(col,"Relay Companion",28,true);
        status = text(col,Session.status,16,false);
        review = button(col,"Review draft in Google Messages",v -> Outbound.review(this,true));
        discard = button(col,"Discard pending draft",v -> Outbound.review(this,false));
        text(col,"1   Pair with your Mac",19,true);
        text(col,"Use trusted Wi-Fi or your own Relay server over mobile data. Scan only your Mac. If Remember is on in Relay, this phone stores the pairing using Android Keystore. Camera frames stay on this phone.",15,false);
        pair = button(col,"Scan Mac code", v -> requestScan());
        test = button(col,"Send a test to the Mac", v -> {
            Session.sendTest();
            ui.removeCallbacks(refresh);
            refresh.run();
        });
        testResult = text(col,"",15,true);
        testResult.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        text(col,"2   Choose what to share",19,true);
        text(col,"Android notification access is broad. Relay forwards only new Google Messages text previews while sharing is on. They can include contact pictures, private messages and codes. Your Mac can save them if you choose.",15,false);
        access = button(col,"Open notification access", v -> {
            try { startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)); }
            catch (ActivityNotFoundException e) { Session.status = "Find Notification access in Settings."; }
        });
        toggle = button(col,"Start sharing previews", v -> Session.enable(Session.enabledAt==0));
        text(col,"3   Send from your Mac",19,true);
        text(col,"Allow this Mac to prepare Google Messages drafts and submit replies to active shared alerts. Review drafts here before sending on your phone.",15,false);
        sms = new CheckBox(this);
        sms.setText("Also allow direct SMS without phone confirmation. Uses the default SMS SIM. Carrier charges may apply.");
        col.addView(sms);
        outbound = button(col,"Allow Mac messaging", v -> {
            if (Outbound.enabled()) { Outbound.disable(); sms.setChecked(false); }
            else allowMessaging();
        });
        text(col,"Disconnect to forget the Mac. Revoke notification access separately in Android Settings. Remembered pairings and preview sharing resume after restart. Direct SMS always requires a fresh opt-in after restart.",14,false);
        disconnect = button(col,"Disconnect", v -> Session.disconnect());
        ScrollView scroll = new ScrollView(this);
        scroll.addView(col);
        setContentView(scroll);
        ui.removeCallbacks(refresh);
        refresh.run();
    }

    private void allowMessaging() {
        if (!Session.paired()) return;
        if (Build.VERSION.SDK_INT >= 33 && checkSelfPermission("android.permission.POST_NOTIFICATIONS") != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, 2);
            return;
        }
        if (sms.isChecked() && checkSelfPermission("android.permission.SEND_SMS") != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{"android.permission.SEND_SMS"}, 3);
            return;
        }
        try { startForegroundService(new Intent(this, Outbound.class).putExtra("sms", sms.isChecked())); }
        catch (RuntimeException e) { Session.status = "Android could not start Mac messaging."; }
    }

    private String localCode;

    private void requestScan() {
        if (checkSelfPermission("android.permission.CAMERA") == PackageManager.PERMISSION_GRANTED) scan();
        else requestPermissions(new String[]{"android.permission.CAMERA"},1);
    }

    @Override public void onRequestPermissionsResult(int code,String[] names,int[] grants) {
        super.onRequestPermissionsResult(code,names,grants);
        if (code == 2 || code == 3) {
            if (grants.length == 1 && grants[0] == PackageManager.PERMISSION_GRANTED) allowMessaging();
            else {
                sms.setChecked(false);
                Session.status = code == 3 ? "Direct SMS unavailable. Tap Allow Mac messaging for drafts and replies."
                        : "Allow Relay notifications to see the messaging controls and draft alerts.";
            }
            return;
        }
        if (code == 4) {
            String qr = localCode;
            localCode = null;
            if (qr != null && grants.length == 1 && grants[0] == PackageManager.PERMISSION_GRANTED) Session.pair(qr);
            else Session.status = "Local network access is needed for Wi-Fi pairing.";
            return;
        }
        for (int result : grants) if (result != PackageManager.PERMISSION_GRANTED) {
            Session.status="Camera access is needed to scan the code.";
            return;
        }
        if (code==1 && grants.length>0) scan();
    }

    private void scan() {
        scanning = true;
        ui.removeCallbacks(refresh);
        LinearLayout col = column();
        text(col,"Scan the code in Relay",22,true);
        SurfaceView preview = new SurfaceView(this);
        preview.getHolder().addCallback(this);
        col.addView(preview,new LinearLayout.LayoutParams(-1,0,1));
        button(col,"Cancel",v -> {release();home();});
        setContentView(col);
    }

    @Override public void surfaceCreated(SurfaceHolder holder) {
        if (!scanning) return;
        try {
            camera = Camera.open();
            camera.setDisplayOrientation(90);
            Camera.Parameters params = camera.getParameters();
            if (params.getSupportedFocusModes().contains(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE))
                params.setFocusMode(Camera.Parameters.FOCUS_MODE_CONTINUOUS_PICTURE);
            params.setPreviewFormat(ImageFormat.NV21);
            camera.setParameters(params);
            camera.setPreviewDisplay(holder);
            camera.startPreview();
            camera.setOneShotPreviewCallback(this::decode);
        } catch (Exception e) {
            release();
            Session.status="Camera unavailable. Check permissions and try again.";
            ui.post(this::home);
        }
    }

    private void decode(byte[] frame,Camera source) {
        if (!scanning || camera!=source) return;
        try {
            Camera.Size size = source.getParameters().getPreviewSize();
            LuminanceSource pixels = new PlanarYUVLuminanceSource(frame,size.width,size.height,0,0,size.width,size.height,false);
            String qr = new QRCodeReader().decode(new BinaryBitmap(new HybridBinarizer(pixels))).getText();
            if ((qr.startsWith("relay1|") || qr.startsWith("relay2|") || qr.startsWith("relay3|") || qr.startsWith("relay4|")) && qr.length()<512) {
                release();
                home();
                if ((qr.startsWith("relay1|") || qr.startsWith("relay3|")) && Build.VERSION.SDK_INT >= 37 &&
                        checkSelfPermission("android.permission.ACCESS_LOCAL_NETWORK") != PackageManager.PERMISSION_GRANTED) {
                    localCode = qr;
                    requestPermissions(new String[]{"android.permission.ACCESS_LOCAL_NETWORK"}, 4);
                } else Session.pair(qr);
                return;
            }
        } catch (Exception ignored) { /* No decodable QR in this frame. */ }
        ui.postDelayed(() -> {
            if (scanning && camera==source) source.setOneShotPreviewCallback(this::decode);
        },180);
    }

    private void release() {
        if (camera!=null) { camera.release(); camera=null; }
    }
    @Override public void surfaceDestroyed(SurfaceHolder h) { release(); }
    @Override public void surfaceChanged(SurfaceHolder h,int format,int w,int height) {}
    @Override protected void onPause() {
        ui.removeCallbacks(refresh);
        release();
        super.onPause();
    }
    @Override protected void onResume() {
        super.onResume();
        if (scanning && camera==null) home();
        if (Session.paired() && PairingStore.messaging() && !Outbound.enabled() &&
                (Build.VERSION.SDK_INT < 33 || checkSelfPermission("android.permission.POST_NOTIFICATIONS") == PackageManager.PERMISSION_GRANTED)) {
            // Resume previously permitted replies and drafts from a visible activity.
            // A cold start never grants direct SMS.
            try { startForegroundService(new Intent(this, Outbound.class)); }
            catch (RuntimeException e) { Session.status = "Tap Allow Mac messaging to reconnect."; }
        }
        ui.removeCallbacks(refresh);
        refresh.run();
    }
}
