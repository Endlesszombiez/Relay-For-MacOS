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
    private Button pair, test, access, toggle, disconnect;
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
        text(col,"1   Pair over Wi-Fi",19,true);
        text(col,"Use the same trusted network. Scan the code in Relay on your Mac. Camera frames stay on this phone.",15,false);
        pair = button(col,"Scan Mac code", v -> requestScan());
        test = button(col,"Send a test to the Mac", v -> {
            Session.sendTest();
            ui.removeCallbacks(refresh);
            refresh.run();
        });
        testResult = text(col,"",15,true);
        testResult.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        text(col,"2   Choose what to share",19,true);
        text(col,"Android notification access is broad. Relay forwards only new Google Messages text previews while sharing is on. They can include private messages and codes. Your Mac displays them in memory.",15,false);
        access = button(col,"Open notification access", v -> {
            try { startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)); }
            catch (ActivityNotFoundException e) { Session.status = "Find Notification access in Settings."; }
        });
        toggle = button(col,"Start sharing previews", v -> Session.enable(Session.enabledAt==0));
        text(col,"Disconnect to forget the Mac. Revoke notification access separately in Android Settings. Pair again after an app restart or session expiry.",14,false);
        disconnect = button(col,"Disconnect", v -> Session.disconnect());
        ScrollView scroll = new ScrollView(this);
        scroll.addView(col);
        setContentView(scroll);
        ui.removeCallbacks(refresh);
        refresh.run();
    }

    private void requestScan() {
        List<String> needed = new ArrayList<>();
        for (String p : new String[]{"android.permission.CAMERA","android.permission.ACCESS_LOCAL_NETWORK"}) {
            if (p.endsWith("NETWORK") && Build.VERSION.SDK_INT<37) continue;
            if (checkSelfPermission(p)!=PackageManager.PERMISSION_GRANTED) needed.add(p);
        }
        if (needed.isEmpty()) scan();
        else requestPermissions(needed.toArray(new String[0]),1);
    }

    @Override public void onRequestPermissionsResult(int code,String[] names,int[] grants) {
        super.onRequestPermissionsResult(code,names,grants);
        for (int result : grants) if (result != PackageManager.PERMISSION_GRANTED) {
            Session.status="Camera and local network access are needed to pair.";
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
            if (qr.startsWith("relay1|") && qr.length()<200) {
                release();
                Session.pair(qr);
                home();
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
        ui.removeCallbacks(refresh);
        refresh.run();
    }
}
