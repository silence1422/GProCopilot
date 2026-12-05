package com.silencelee.agent;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

/**
 * 显示器重启或 Agent 升级后启动前台服务，恢复对应变体的 TCP 入口。
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        // 认证秘密不通过 Intent 传递；服务从 TokenStore 读取已配对凭据。
        Intent service = new Intent(context, AgentService.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(service);
        } else {
            context.startService(service);
        }
    }
}
