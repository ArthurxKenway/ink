package com.winlator.contentdialog;

import android.content.Context;
import android.view.View;
import android.widget.ArrayAdapter;
import android.widget.CheckBox;
import android.widget.Spinner;

import com.winlator.R;
import com.winlator.container.DXWrappers;
import com.winlator.core.AppUtils;
import com.winlator.core.DefaultVersion;
import com.winlator.core.EnvVars;
import com.winlator.core.GeneralComponents;
import com.winlator.core.KeyValueSet;
import com.winlator.core.StringUtils;
import com.winlator.widget.GPUCardAdapter;

import java.util.Arrays;
import java.util.List;
import java.util.Locale;

public class WineD3DConfigDialog {
    public static void setEnvVars(KeyValueSet config, EnvVars envVars) {
        envVars.put("WINE_D3D_CONFIG", String.join(",",
            "renderer="+config.get("renderer", "gl"),
            "csmt="+config.getHexString("csmt", 3),
            "VideoPciDeviceID="+config.getHexString("VideoPciDeviceID", 1728),
            "VideoPciVendorID="+config.getHexString("VideoPciVendorID", 4318),
            "OffscreenRenderingMode="+config.get("OffscreenRenderingMode", "fbo"),
            "strict_shader_math="+config.getHexString("strict_shader_math", 1),
            "VideoMemorySize="+config.get("VideoMemorySize", "4096")
        ));
    }
}