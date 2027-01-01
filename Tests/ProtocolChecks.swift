import Foundation

@main struct ProtocolChecks {
    @MainActor static func main() async throws {
        precondition(RouterProtocol.isTarget(["software_version":"BD_UKH3GMC801AV1.0.0B15"]))
        precondition(!RouterProtocol.isTarget(["model_name":"MC801A1","software_version":"BD_UKH3GMC801AV1.0.0B15"]))
        let mask = try RouterProtocol.lteMask([1,3,20],auto:false)
        precondition(mask == "0x80005")
        let full = try RouterProtocol.lteMask([],auto:true)
        precondition(full == "0xA3E2AB0908DF")
        let stc = try RouterProtocol.lteMask([28,8,3,1,40],auto:false)
        precondition(stc == "0x8008000085")
        let nr = try RouterProtocol.nrMask([77,78],auto:false)
        precondition(nr == "77,78")
        let nrAuto = try RouterProtocol.nrMask([],auto:true)
        precondition(!nrAuto.split(separator:",").contains("40"))
        let n40 = try RouterProtocol.nrMask([40],auto:false)
        precondition(n40 == "40")
        let stcNR = try RouterProtocol.nrMask(RouterProtocol.saudiNRCores["STC"]!,auto:false)
        let mobilyNR = try RouterProtocol.nrMask(RouterProtocol.saudiNRCores["Mobily"]!,auto:false)
        let zainNR = try RouterProtocol.nrMask(RouterProtocol.saudiNRCores["Zain"]!,auto:false)
        precondition(stcNR == "40,77,78")
        precondition(mobilyNR == "41,77,78")
        precondition(zainNR == "41,78")
        precondition(RouterProtocol.saudiNRCores.values.allSatisfy { $0.isSubset(of: Set(RouterProtocol.nrBands)) })
        precondition(RouterProtocol.saudiNRExploratory.values.allSatisfy { $0.isSubset(of: Set(RouterProtocol.nrBands)) })
        precondition(RouterProtocol.loginHash(password:"test-password",challenge:"TEST-CHALLENGE") == "6E91DF3725841D03A287BD5320231D0E744A1DBCC72E3AD2F9A74AB155223F7E")
        // service.js on this model always signs AD with MD5; the SHA256
        // flag governs the login password hash only, never the AD form.
        precondition(RouterProtocol.actionToken(inner:"A",firmware:"B",rd:"C") == "8355574ccfa306137c31960060c24c96")
        // Raw values are hashed exactly as reported, spaces included.
        precondition(RouterProtocol.actionToken(inner:"A",firmware:"B",rd:" C ") != "8355574ccfa306137c31960060c24c96")
        precondition(RouterAPI.statusFields.components(separatedBy:",").contains("loginfo"))
        let valid = try RouterProtocol.localURL(address:"192.168.0.1")
        precondition(valid.absoluteString == "http://192.168.0.1")
        precondition((try? RouterProtocol.localURL(address:"8.8.8.8")) == nil)
        precondition((try? RouterProtocol.localURL(address:"192.168.0.1/")) == nil)
        precondition((try? RouterProtocol.lteMask([],auto:false)) == nil)
        precondition((try? RouterProtocol.nrMask([999],auto:false)) == nil)
        precondition(RouterProtocol.form(["x":"a+b & c"]) == "x=a%2Bb%20%26%20c")
        let fields: [String:String] = [
            "network_type":"ENDC","net_select":"LTE_AND_5G",
            "wan_active_band":"LTE BAND 3","wan_active_channel":"1279","lte_rsrp":"-98",
            "nr5g_action_band":"n77","nr5g_action_channel":"656640","Z5g_rsrp":"-102",
            "lte_ca_pcell_bandwidth":"15","wan_lte_ca":"ca_activated",
            "lte_multi_ca_scell_info":"1,30,1,3,1392,15.0;2,31,1,1,250,20.0"
        ]
        let snapshot = RadioSnapshot(fields: fields)
        precondition(snapshot.lte == "B3" && snapshot.nr == "n77")
        precondition(snapshot.dual == .active)
        precondition(snapshot.secondary.count == 2)
        precondition(snapshot.secondary[0].band == 3)
        precondition(snapshot.reportedLTEBandwidth == 50)
        var idle = fields
        idle["wan_lte_ca"] = "ca_deactivated"
        precondition(RadioSnapshot(fields:idle).reportedLTEBandwidth == nil)
        idle["network_type"] = "LTE-NSA"; idle["nr5g_action_channel"] = ""; idle["Z5g_rsrp"] = ""
        precondition(RadioSnapshot(fields:idle).dual == .waiting)
        idle["net_select"] = "Only_5G"; idle["network_type"] = "NR5G-SA"
        precondition(RadioSnapshot(fields:idle).modeBlocksDual)
        precondition(RadioSnapshot(fields:idle).dual == .single)
        precondition(RadioSnapshot(fields:[:]).dual == .unknown)
        // Automatic or unconfirmed configured mode never blocks applying
        // both masks, whatever the momentary attachment; only a confirmed
        // single-generation configured mode does.
        for mode in ["WL_AND_5G","4G_AND_5G","NETWORK_auto"] {
            for attachment in ["LTE","NO_SERVICE","SA"] {
                let auto = ["network_type":attachment,"net_select":mode]
                precondition(!RadioSnapshot(fields:auto).modeBlocksDual,"\(mode) \(attachment)")
            }
        }
        let uncertain = ["network_type":"NO_SERVICE","net_select":"WL_AND_5G","net_select_mode":"Only_LTE"]
        precondition(!RadioSnapshot(fields:uncertain).modeBlocksDual)
        // net_select is the configured bearer preference;
        // net_select_mode is automatic/manual operator selection and
        // must not veto it into an unconfirmed mode.
        let operatorAuto = ["network_type":"ENDC","net_select":"LTE_AND_5G","net_select_mode":"auto_select",
                            "current_network_mode":"LTE_AND_5G"]
        precondition(NetworkMode.confirmed(operatorAuto) == .nsa)
        precondition(!RadioSnapshot(fields:operatorAuto).modeUncertain)
        let lteOperatorAuto = ["network_type":"LTE","net_select":"Only_LTE","net_select_mode":"auto_select"]
        precondition(NetworkMode.confirmed(lteOperatorAuto) == .lte && RadioSnapshot(fields:lteOperatorAuto).modeBlocksDual)
        precondition(!RadioSnapshot(fields:["network_type":"LTE"]).modeBlocksDual)
        for mode in ["Only_LTE","Only_5G","Only_WCDMA"] {
            let single = ["network_type":"ENDC","net_select":mode]
            precondition(RadioSnapshot(fields:single).modeBlocksDual,mode)
        }
        precondition(!RadioSnapshot(fields:["network_type":"SA","net_select":"LTE_AND_5G"]).modeBlocksDual)
        // LTE-only attachment under an automatic mode: stored NSA/SA
        // locks may differ; the generic mask is authoritative and the
        // disagreement is not a conflict. Under Only_LTE it still is.
        let autoLTE = ["network_type":"LTE","net_select":"WL_AND_5G","nr5g_band_mask":"78",
                       "nr5g_nsa_band_lock":"77","nr5g_sa_band_lock":"41"]
        precondition(!NRMaskReading(RadioSnapshot(fields:autoLTE)).conflictDetected)
        precondition(NRMaskReading(RadioSnapshot(fields:autoLTE)).bands == [78])
        var autoNoGeneric = autoLTE; autoNoGeneric.removeValue(forKey:"nr5g_band_mask")
        precondition(!NRMaskReading(RadioSnapshot(fields:autoNoGeneric)).conflictDetected)
        precondition(NRMaskReading(RadioSnapshot(fields:autoNoGeneric)).bands == nil)
        var onlyLTE = autoLTE; onlyLTE["net_select"] = "Only_LTE"
        precondition(NRMaskReading(RadioSnapshot(fields:onlyLTE)).conflictDetected)
        // An incomplete capability scan merges into known capabilities;
        // a complete scan replaces them.
        var knownCaps = RouterCapabilities(); knownCaps.reboot = true; knownCaps.inspected = true
        var partialCaps = RouterCapabilities(); partialCaps.dns = true
        let mergedCaps = knownCaps.merged(with:partialCaps)
        precondition(mergedCaps.reboot && mergedCaps.dns && !mergedCaps.inspected)
        var completeCaps = RouterCapabilities(); completeCaps.inspected = true
        precondition(!knownCaps.merged(with:completeCaps).reboot)
        precondition(RouterRequestMetrics(duration: 0.123, httpStatus: 200)?.durationMS == 123)
        precondition(RouterRequestMetrics(duration: -1, httpStatus: 200) == nil)
        precondition(RouterRequestMetrics(duration: .infinity, httpStatus: nil) == nil)
        precondition(RouterRequestMetrics(duration: 1, httpStatus: 999)?.httpStatus == nil)
        let diagnostic = LocalOnlyDelegate()
        precondition(diagnostic.metricsSnapshot() == nil)
        diagnostic.record(RouterRequestMetrics(duration: 0.2, httpStatus: 403)!)
        precondition(diagnostic.metricsSnapshot()?.httpStatus == 403)
        try await verifyReview15()
        try await verifyWriteEvidence()
        try await verifyB11()
        try await verifyB11Entry()
        try await verifyB11BindingAndSecondStep()
        try await verifyProfileSafety()
        try await verifyIndependentRestore()
        try await verifyResetSessionContinuity()
        try await verifyStaleLTEConfirmation()
        try verifyAdvancedModels()
        try await verifyGamingModels()
        try await verifyAdvancedTransport()
        try await verifyTransport()
        try await verifyBandDiscoveryRegression()
        try await verifyAdministrationAndRestart()
        try await verifyNeighborLockSchemaAndDisplayedReading()
        try await verifyNRConfirmation()
        verifyNeighborHistoryQuality()
        try await verifyWiFiContinuity()
        try await verifyRecoveryBoundary()
        try await verifyAdministrationRecovery()
        try await verifyNonIdempotentDispatch()
        try await verifyPartialIdentity()
        try await verifyLoginResultCodes()
        print("Protocol and EN-DC fixture checks passed")
    }
}
