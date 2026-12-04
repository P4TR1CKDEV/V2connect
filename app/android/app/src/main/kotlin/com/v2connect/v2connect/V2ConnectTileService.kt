package com.v2connect.v2connect

import android.content.Intent
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService

class V2ConnectTileService : TileService() {

    override fun onStartListening() {
        super.onStartListening()
        refreshTile()
    }

    override fun onClick() {
        super.onClick()
        if (V2ConnectVpnService.isRunning) {
            V2ConnectVpnService.onDisconnectRequested?.invoke()
            val stopIntent = Intent(this, V2ConnectVpnService::class.java).apply {
                action = V2ConnectVpnService.ACTION_STOP
            }
            startService(stopIntent)
        } else {
            val launch = Intent(this, MainActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivityAndCollapse(launch)
        }
        refreshTile()
    }

    private fun refreshTile() {
        val tile = qsTile ?: return
        tile.state = if (V2ConnectVpnService.isRunning) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = "V2connect"
        tile.updateTile()
    }
}
