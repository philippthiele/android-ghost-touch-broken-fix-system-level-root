package com.helper.recoverysideload;

import android.app.Activity;
import android.os.Bundle;
import android.os.RecoverySystem;
import java.io.File;
import java.io.FileWriter;

/**
 * System-privileged helper app that reboots directly into recovery sideload mode.
 *
 * This app must be signed with the AOSP platform test key and declare
 * android:sharedUserId="android.uid.system" to get the RECOVERY permission.
 *
 * On launch it writes "--sideload" to /cache/recovery/command and reboots.
 * Recovery reads this command and enters sideload mode automatically,
 * bypassing the menu (which ghost touches would immediately dismiss).
 */
public class MainActivity extends Activity {
    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        try {
            File dir = new File("/cache/recovery");
            dir.mkdirs();
            FileWriter fw = new FileWriter(new File(dir, "command"));
            fw.write("--sideload\n");
            fw.close();

            android.os.PowerManager pm =
                (android.os.PowerManager) getSystemService(POWER_SERVICE);
            pm.reboot("recovery");
        } catch (Exception e) {
            e.printStackTrace();
            try {
                File zipFile = new File("/sdcard/update.zip");
                RecoverySystem.installPackage(this, zipFile);
            } catch (Exception e2) {
                e2.printStackTrace();
            }
        }
    }
}
