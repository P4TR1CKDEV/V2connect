package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"sync"
	"time"
	"unsafe"

	"github.com/imran/v2connect/core/internal/autostart"
	"github.com/imran/v2connect/core/internal/config"
	"github.com/imran/v2connect/core/internal/engine"
	"github.com/imran/v2connect/core/internal/fileassoc"
	"github.com/imran/v2connect/core/internal/hotspot"
	"github.com/imran/v2connect/core/internal/payload"
	"github.com/imran/v2connect/core/internal/tools"
	"github.com/imran/v2connect/core/internal/uri"
	"github.com/imran/v2connect/core/internal/vcconfig"
)

var (
	initOnce   sync.Once
	coreEngine *engine.Engine
)

func getEngine() *engine.Engine {
	initOnce.Do(func() {
		coreEngine = engine.New()
	})
	return coreEngine
}

type apiResponse struct {
	OK    bool   `json:"ok"`
	Error string `json:"error,omitempty"`
	Data  any    `json:"data,omitempty"`
}

func jsonOK(data any) *C.char {
	b, _ := json.Marshal(apiResponse{OK: true, Data: data})
	return C.CString(string(b))
}

func jsonErr(err error) *C.char {
	msg := "unknown error"
	if err != nil {
		msg = err.Error()
	}
	b, _ := json.Marshal(apiResponse{OK: false, Error: msg})
	return C.CString(string(b))
}

//export V2Core_Version
func V2Core_Version() *C.char {
	return jsonOK(map[string]string{
		"name":    "v2core",
		"version": "1.0.0",
	})
}

//export V2Core_ResolveHost
func V2Core_ResolveHost(hostname *C.char) *C.char {
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	res, err := tools.ResolveHost(ctx, C.GoString(hostname))
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(res)
}

//export V2Core_IPGeoLookup
func V2Core_IPGeoLookup(ipOrEmpty *C.char) *C.char {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	st := getEngine().Status()
	proxyAddr := ""
	if st.State == "connected" {
		proxyAddr = st.HTTPListen
	}
	res, err := tools.LookupIPGeo(ctx, C.GoString(ipOrEmpty), proxyAddr)
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(res)
}

//export V2Core_ParseURI
func V2Core_ParseURI(link *C.char) *C.char {
	prof, err := uri.Parse(C.GoString(link))
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(prof)
}

//export V2Core_FormatURI
func V2Core_FormatURI(profileJSON *C.char) *C.char {
	var prof config.Profile
	if err := json.Unmarshal([]byte(C.GoString(profileJSON)), &prof); err != nil {
		return jsonErr(err)
	}
	link, err := uri.Format(prof)
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(map[string]string{"uri": link})
}

//export V2Core_GetAutoStart
func V2Core_GetAutoStart() *C.char {
	return jsonOK(map[string]bool{"enabled": autostart.IsEnabled()})
}

//export V2Core_SetAutoStart
func V2Core_SetAutoStart(exePath *C.char, enabled C.int) *C.char {
	if err := autostart.SetEnabled(C.GoString(exePath), enabled != 0); err != nil {
		return jsonErr(err)
	}
	return jsonOK(map[string]bool{"enabled": enabled != 0})
}

//export V2Core_FetchSubscription
func V2Core_FetchSubscription(subURL *C.char) *C.char {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	profs, err := tools.FetchSubscription(ctx, C.GoString(subURL))
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(profs)
}

//export V2Core_BatchPing
func V2Core_BatchPing(targetsJSON *C.char) *C.char {
	var targets []tools.PingTarget
	if err := json.Unmarshal([]byte(C.GoString(targetsJSON)), &targets); err != nil {
		return jsonErr(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	return jsonOK(tools.BatchTCPPing(ctx, targets, 3*time.Second))
}

//export V2Core_CheckHosts
func V2Core_CheckHosts(reqJSON *C.char) *C.char {
	var req tools.HostCheckRequest
	if err := json.Unmarshal([]byte(C.GoString(reqJSON)), &req); err != nil {
		return jsonErr(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	return jsonOK(tools.CheckHosts(ctx, req))
}

//export V2Core_ListProcesses
func V2Core_ListProcesses() *C.char {
	procs, err := tools.ListRunningProcesses()
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(procs)
}

//export V2Core_GetLocalIPs
func V2Core_GetLocalIPs() *C.char {
	return jsonOK(tools.LocalIPv4Addresses())
}

//export V2Core_RegisterVCFileAssoc
func V2Core_RegisterVCFileAssoc(exePath *C.char) *C.char {
	if err := fileassoc.RegisterVC(C.GoString(exePath)); err != nil {
		return jsonErr(err)
	}
	return jsonOK(true)
}

//export V2Core_GetHWID
func V2Core_GetHWID() *C.char {
	return jsonOK(map[string]string{
		"hwid": vcconfig.DeviceHWID(),
	})
}

//export V2Core_Start
func V2Core_Start(profileJSON *C.char, settingsJSON *C.char) *C.char {
	var prof config.Profile
	if err := json.Unmarshal([]byte(C.GoString(profileJSON)), &prof); err != nil {
		return jsonErr(err)
	}
	settings := config.DefaultRuntimeSettings()
	if settingsJSON != nil {
		raw := C.GoString(settingsJSON)
		if raw != "" {
			if err := json.Unmarshal([]byte(raw), &settings); err != nil {
				return jsonErr(err)
			}
		}
	}
	if err := getEngine().Start(prof, settings); err != nil {
		return jsonErr(err)
	}
	return jsonOK(getEngine().Status())
}

//export V2Core_StartVC
func V2Core_StartVC(vcBase64 *C.char, openOptsJSON *C.char, settingsJSON *C.char) *C.char {
	rawVC, err := base64.StdEncoding.DecodeString(C.GoString(vcBase64))
	if err != nil {
		return jsonErr(err)
	}
	var openOpts vcconfig.OpenOptions
	if openOptsJSON != nil && C.GoString(openOptsJSON) != "" {
		if err := json.Unmarshal([]byte(C.GoString(openOptsJSON)), &openOpts); err != nil {
			return jsonErr(err)
		}
	}
	settings := config.DefaultRuntimeSettings()
	if settingsJSON != nil && C.GoString(settingsJSON) != "" {
		if err := json.Unmarshal([]byte(C.GoString(settingsJSON)), &settings); err != nil {
			return jsonErr(err)
		}
	}
	header, err := getEngine().StartFromVC(rawVC, openOpts, settings)
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(map[string]any{
		"header": header,
		"status": getEngine().Status(),
	})
}

//export V2Core_Stop
func V2Core_Stop() *C.char {
	getEngine().Stop()
	return jsonOK(getEngine().Status())
}

//export V2Core_GetStatus
func V2Core_GetStatus() *C.char {
	return jsonOK(getEngine().Status())
}

//export V2Core_GetStats
func V2Core_GetStats() *C.char {
	return jsonOK(getEngine().Stats())
}

//export V2Core_PollLogs
func V2Core_PollLogs(afterSeq C.ulonglong) *C.char {
	return jsonOK(getEngine().Logger().PollAfter(uint64(afterSeq)))
}

//export V2Core_ClearLogs
func V2Core_ClearLogs() *C.char {
	getEngine().Logger().Clear()
	return jsonOK(true)
}

//export V2Core_TestPing
func V2Core_TestPing(probeURL *C.char) *C.char {
	urlStr := ""
	if probeURL != nil {
		urlStr = C.GoString(probeURL)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	ms, err := getEngine().MeasurePing(ctx, urlStr)
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(map[string]int64{"ping_ms": ms})
}

//export V2Core_InspectVC
func V2Core_InspectVC(vcBase64 *C.char) *C.char {
	rawVC, err := base64.StdEncoding.DecodeString(C.GoString(vcBase64))
	if err != nil {
		return jsonErr(err)
	}
	hdr, err := vcconfig.Inspect(rawVC)
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(hdr)
}

//export V2Core_ExportVC
func V2Core_ExportVC(profileJSON *C.char, exportOptsJSON *C.char) *C.char {
	var prof config.Profile
	if err := json.Unmarshal([]byte(C.GoString(profileJSON)), &prof); err != nil {
		return jsonErr(err)
	}
	var opts vcconfig.ExportOptions
	if exportOptsJSON != nil && C.GoString(exportOptsJSON) != "" {
		if err := json.Unmarshal([]byte(C.GoString(exportOptsJSON)), &opts); err != nil {
			return jsonErr(err)
		}
	}
	raw, err := vcconfig.Export(prof, opts)
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(map[string]string{
		"vc_base64": base64.StdEncoding.EncodeToString(raw),
		"vc_uri":    vcconfig.EncodeURI(raw),
	})
}

//export V2Core_BuildPayload
func V2Core_BuildPayload(method *C.char, host *C.char, split C.int, frontInject C.int, keepAlive C.int, dualConnect C.int) *C.char {
	p := payload.BuildQuickPayload(
		C.GoString(method),
		C.GoString(host),
		split != 0,
		frontInject != 0,
		keepAlive != 0,
		dualConnect != 0,
	)
	return jsonOK(map[string]string{"payload": p})
}

//export V2Core_HotspotStatus
func V2Core_HotspotStatus(httpPort C.int, socksPort C.int, proxyShared C.int) *C.char {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	st, err := hotspot.GetStatus(ctx, int(httpPort), int(socksPort), proxyShared != 0)
	if err != nil {
		return jsonErr(err)
	}
	return jsonOK(st)
}

//export V2Core_HotspotStart
func V2Core_HotspotStart(reqJSON *C.char) *C.char {
	var req struct {
		SSID       string `json:"ssid"`
		Passphrase string `json:"passphrase"`
		HTTPPort   int    `json:"http_port"`
		SOCKSPort  int    `json:"socks_port"`
	}
	if reqJSON != nil && C.GoString(reqJSON) != "" {
		if err := json.Unmarshal([]byte(C.GoString(reqJSON)), &req); err != nil {
			return jsonErr(err)
		}
	}
	if req.HTTPPort <= 0 {
		req.HTTPPort = 10809
	}
	if req.SOCKSPort <= 0 {
		req.SOCKSPort = 10808
	}
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	st, err := hotspot.Start(ctx, req.SSID, req.Passphrase, req.HTTPPort, req.SOCKSPort)
	if err != nil {
		getEngine().Logger().Error("HOTSPOT", "Failed to start Windows Wi-Fi Hotspot: %v", err)
		return jsonErr(err)
	}
	getEngine().Logger().Info("HOTSPOT", "Windows Wi-Fi Hotspot ON (SSID=%q, Proxy=%s:%d / SOCKS :%d)",
		st.SSID, st.GatewayIP, st.HTTPPort, st.SOCKSPort)
	return jsonOK(st)
}

//export V2Core_HotspotStop
func V2Core_HotspotStop(httpPort C.int, socksPort C.int, proxyShared C.int) *C.char {
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	st, err := hotspot.Stop(ctx, int(httpPort), int(socksPort), proxyShared != 0)
	if err != nil {
		getEngine().Logger().Error("HOTSPOT", "Failed to stop Windows Wi-Fi Hotspot: %v", err)
		return jsonErr(err)
	}
	getEngine().Logger().Info("HOTSPOT", "Windows Wi-Fi Hotspot stopped")
	return jsonOK(st)
}

//export V2Core_FreeString
func V2Core_FreeString(ptr *C.char) {
	if ptr != nil {
		C.free(unsafe.Pointer(ptr))
	}
}

func main() {}
