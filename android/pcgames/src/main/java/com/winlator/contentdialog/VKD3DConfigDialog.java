package com.winlator.contentdialog;

import android.content.Context;
import android.view.View;
import android.widget.Spinner;

import com.winlator.R;
import com.winlator.core.AppUtils;
import com.winlator.core.DefaultVersion;
import com.winlator.core.EnvVars;
import com.winlator.core.GeneralComponents;
import com.winlator.core.KeyValueSet;
import com.winlator.xenvironment.RootFS;

public class VKD3DConfigDialog {
    public static final String DEFAULT_FEATURE_LEVEL = "12.1";

    public static void setEnvVars(KeyValueSet config, EnvVars envVars) {
        envVars.put("DXVK_LOG_LEVEL", "none");
        envVars.put("VKD3D_DEBUG", "none");
        envVars.put("VKD3D_CONFIG", "skip_application_workarounds,no_upload_hvv,nodxr,no_staggered_submit");
        envVars.put("DXVK_STATE_CACHE_PATH", RootFS.getDosUserCachePath());
        envVars.put("VKD3D_FEATURE_LEVEL", config.get("featureLevel", VKD3DConfigDialog.DEFAULT_FEATURE_LEVEL).replace(".", "_"));
        envVars.put("VKD3D_SHADER_CACHE_PATH", RootFS.getDosUserCachePath());
    }
}