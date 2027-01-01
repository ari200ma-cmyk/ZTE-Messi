const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const source = fs.readFileSync(path.join(__dirname,"../Diagnostics/Router_ReadOnly_Diagnostic.js"),"utf8");
let calls=[], result, download;
class MockURL extends URL {
    static createObjectURL() { return "blob:mock"; }
    static revokeObjectURL() {}
}
const origin="http://192.168.0.1";
const context={
    location:{hostname:"192.168.0.1",protocol:"http:",origin},
    URL:MockURL, URLSearchParams, Blob, AbortSignal,
    document:{createElement(){return {click(){download=this.download;}};}},
    setTimeout: fn => fn(),
    fetch: async (url,options)=>{
        const u=new URL(url);
        assert.equal(u.origin,origin);
        assert.equal(options.method,"GET");
        assert.equal(options.redirect,"error");
        assert(options.signal instanceof AbortSignal);
        calls.push(u.pathname);
        const output = u.pathname.startsWith("/goform/") ?
            JSON.stringify({network_type:"ENDC",wan_active_band:"LTE BAND 3",nr5g_action_band:"n77",wa_inner_version:"B15",password:"FAKE_SECRET",stok:"FAKE_TOKEN",imei:"FAKE_IMEI",wan_ipaddr:"FAKE_IP"}) :
            u.pathname==="/js/config/config.js" ? 'var x={DEVICE:"cpe/MF253V"};' :
            'var x={AUTO_MODES:[{name:"auto",value:"4G_AND_5G"},{name:"nsa",value:"LTE_AND_5G"}]};';
        return {ok:true,text:async()=>output};
    },
    console:{log(s){result=JSON.parse(s);},error(...args){throw new Error(args.join(" "))}},
};
(async()=>{
    await vm.runInNewContext(source, context);
    assert.equal(calls.length,3);
    assert.equal(result.fields.network_type,"ENDC");
    assert.equal(result.fields.nr5g_action_band,"n77");
    assert.equal(download,"router-diagnostics.json");
    assert.equal(result.webUI.advertisedModes.join(","),"4G_AND_5G,LTE_AND_5G");
    assert(!JSON.stringify(result).includes("FAKE_"));
    assert(calls.every(p=>p!=="/goform/goform_set_cmd_process"));
    console.log("PASS: mock diagnostic GET-only, local origin, filtered output and mode discovery.");
})().catch(error=>{console.error(error);process.exitCode=1;});
