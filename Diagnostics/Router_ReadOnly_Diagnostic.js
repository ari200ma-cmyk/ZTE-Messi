/* Radar ZTE MC801A – read-only diagnostic.
 * Run once in the developer console of the authenticated router page.
 * Only same-origin GET requests are made; no POST/SET/firmware/update/reboot commands.
 * Never outputs IMEI, IMSI, IP addresses, passwords, cookies, RD or Wi-Fi details.
 */
(async () => {
  "use strict";
  if (location.hostname !== "192.168.0.1" || !["http:", "https:"].includes(location.protocol)) {
    throw new Error("افتح واجهة الراوتر 192.168.0.1 وسجل الدخول أولاً.");
  }
  const fields = [
    "model_name","product_name","hardware_version","web_version",
    "wa_inner_version","cr_version","software_version",
    "network_type","net_select","net_select_mode","current_network_mode","ppp_status",
    "rmcc","rmnc","lte_band_lock","lte_band_mask","nr5g_band_mask",
    "wan_active_band","wan_active_channel","lte_pci","lte_rsrp","lte_rsrq","lte_snr",
    "lte_ca_pcell_band","lte_ca_pcell_bandwidth","lte_ca_scell_band","lte_ca_scell_bandwidth",
    "lte_ca_scell_arfcn","lte_multi_ca_scell_info","wan_lte_ca",
    "lte_ca_scell_present","lte_ca_scell_ca_activated","nr5g_action_band",
    "nr5g_action_channel","nr5g_pci","Z5g_rsrp","Z5g_rsrq","Z5g_SINR","nr5g_action_bandwidth"
  ];
  const get = async path => {
    const url = new URL(path, location.origin);
    if (url.origin !== location.origin) throw new Error("Blocked non-local URL");
    const response = await fetch(url.href, {
      method:"GET", credentials:"same-origin", cache:"no-store", redirect:"error",
      signal:AbortSignal.timeout(10000)
    });
    if (!response.ok) throw new Error("HTTP " + response.status);
    return response.text();
  };
  const query = new URLSearchParams({isTest:"false",cmd:fields.join(","),multi_data:"1"});
  const raw = JSON.parse(await get("/goform/goform_get_cmd_process?" + query));
  if (!raw || typeof raw !== "object" || Array.isArray(raw) || !("network_type" in raw || "wa_inner_version" in raw)) {
    throw new Error("تعذر قراءة الحالة. تحقق من تسجيل الدخول إلى الراوتر.");
  }
  const safe = Object.fromEntries(fields.filter(k => typeof raw[k] === "string" || typeof raw[k] === "number").map(k => [k,raw[k]]));
  // Static web UI configuration discovery: never evaluate or return the raw JS.
  const config = {device:null,advertisedModes:[],status:"not_read"};
  try {
    const main = await get("/js/config/config.js");
    const device = main.match(/\bDEVICE\s*:\s*["']([\w-]+(?:\/[\w-]+)*)["']/);
    if (device) {
      config.device = device[1];
      const specific = await get("/js/config/" + device[1] + "/config.js");
      const list = specific.match(/\bAUTO_MODES\s*:\s*\[([\s\S]*?)\]/);
      if (list) {
        const legal = new Set(["4G_AND_5G","WL_AND_5G","LTE_AND_5G","Only_5G","Only_LTE","NETWORK_auto","Only_WCDMA","WCDMA_AND_LTE"]);
        config.advertisedModes = [...new Set([...list[1].matchAll(/\bvalue\s*:\s*["']([^"']+)["']/g)].map(m=>m[1]).filter(m=>legal.has(m)))];
      }
      config.status = "read";
    } else { config.status = "device_path_not_found"; }
  } catch { config.status = "unavailable"; }
  const result = JSON.stringify({diagnostic:"Radar-read-only",capturedAt:new Date().toISOString(),fields:safe,webUI:config},null,2);
  console.log(result);
  // A local file download only; the router is not modified and nothing is uploaded.
  const link = document.createElement("a");
  const url = URL.createObjectURL(new Blob([result],{type:"application/json"}));
  link.href = url;
  link.download = "router-diagnostics.json";
  link.click();
  setTimeout(()=>URL.revokeObjectURL(url),1000);
  return "تمت القراءة فقط. أرسل ملف router-diagnostics.json.";
})().catch(error => console.error("Radar:",error.message));
