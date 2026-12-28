// SPDX-License-Identifier: Apache-2.0

package org.example.gnatllvm.jni;

import android.app.Activity;
import android.os.Bundle;
import android.util.Log;
import android.widget.TextView;
import java.util.Arrays;

/** Calls Ada and shows what it says. */
public class MainActivity extends Activity {
    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        int[] values = {3, 1, 2};
        String text = Ada.greet("Java")
                + "\nsorted: " + Arrays.toString(Ada.sort(values))
                + "\nadded up by tasks: " + Ada.sumWithTasks(values)
                + "\n1 / 0 = " + Ada.divideOrZero(1, 0) + ", handled in Ada";
        TextView view = new TextView(this);
        view.setTextSize(20);
        view.setText(text);
        setContentView(view);
        Log.i("GnatLLVM", text);
    }
}
