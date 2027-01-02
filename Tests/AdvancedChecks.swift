import Foundation

@MainActor func verifyAdvancedModels() throws {
    precondition(technicalNumber(-92) == "−92" && technicalNumber(18.25) == "18.2")
    let fields = ["network_type":"LTE","net_select":"Only_LTE","wan_active_band":"B3",
                  "wan_active_channel":"1300","lte_pci":"1e","lte_rsrp":"-94","lte_snr":"-3"]
    let measured = GameRecord(kind:.icmp,context:GameContext(fields),label:"fixture",samples:[21,nil,22])
    // `now` must not precede the record: the probe age filter
    // (0...3600) would reject a record dated after it.
    let now = Date()
    let read = DashboardEvidence(fields:fields,records:[measured],connected:true,updated:now,now:now)
    precondition(read.fresh && read.primary.first?.band == "B3" && read.probe?.id == measured.id)
    precondition(read.suggestion?.contains("B3") == true)
    let staleDashboard = DashboardEvidence(fields:fields,records:[measured],connected:true,updated:now.addingTimeInterval(-11),now:now)
    precondition(!staleDashboard.fresh && staleDashboard.primary.isEmpty && staleDashboard.probe == nil && staleDashboard.suggestion == nil)
    let other = fields.merging(["lte_pci":"2f"]) { _,new in new }
    precondition(DashboardEvidence(fields:other,records:[measured],connected:true,updated:now,now:now).probe == nil)

    let unknown = "لم تتوفر قراءة للتحقق"
    precondition(AdvancedCommand.lteCell(0,0,true).readback(["lte_pci_lock":"","lte_earfcn_lock":""]) == unknown)
    precondition(AdvancedCommand.nrCell(0,0,0,0,true).readback(["nr5g_cell_lock":""]) == unknown)
    precondition(AdvancedCommand.wan(true).readback(["ppp_status":"not_connected"]) == unknown)
    precondition(AdvancedCommand.mode(.lte).readback(["net_select_mode":" Only_LTE "]).contains("مطابق"))
    precondition(AdvancedCommand.mode(.lte).readback(["net_select":"Only_LTE","current_network_mode":"Only_5G"]) == unknown)
    precondition(AdvancedCommand.lteCell(30,1300,false).readback(["lte_pci_lock":"30","lte_earfcn_lock":"1300"]) == unknown)
    precondition(AdvancedCommand.nrCell(0,0,0,0,true).readback(["nr5g_cell_lock":"0,0,0,0"]).contains("مطابق"))
    let t = Date(timeIntervalSince1970: 100)
    var meter = TrafficMeter()
    meter.record(["realtime_rx_bytes":"1000000","realtime_tx_bytes":"0"], at:t)
    precondition(meter.down == nil)
    meter.record(["realtime_rx_bytes":"3000000","realtime_tx_bytes":"500000"], at:t.addingTimeInterval(2))
    precondition(meter.down == 8 && meter.up == 2 && meter.peakDown == 8)
    meter.record(["realtime_rx_bytes":"10","realtime_tx_bytes":"0"], at:t.addingTimeInterval(4))
    precondition(meter.down == nil && meter.peakDown == 8)
    meter.resetPeak()
    precondition(meter.peakDown == nil)
    let f = ["network_type":"ENDC","wan_active_band":"LTE BAND 3","wan_active_channel":"1300",
             "lte_rsrp":"-90","lte_pci":"1e","cell_id":"1a2b3c4","wan_lte_ca":"ca_deactivated",
             "lte_multi_ca_scell_info":"1,31,1,1,300,20","lte_band_lock":"0x5",
             "nr5g_nsa_band_lock":"78","nr5g_action_band":"n78","Z5g_rsrp":"-100","nr5g_action_channel":"640000"]
    meter.record(["realtime_rx_bytes":"50","realtime_time":"30"], at:t.addingTimeInterval(6))
    meter.record(["realtime_rx_bytes":"10000","realtime_time":"1"], at:t.addingTimeInterval(8))
    precondition(meter.down == nil)
    var signals = f
    signals["nr5g_pci"] = "1a"
    signals["Z5g_RSRQ"] = "-15"
    signals["lte_rssi"] = "-61"
    signals["lte_snr"] = "NaN"
    signals["lte_multi_ca_scell_info"] = "1,31,1,3,1392,15;2,32,1,3,1400,20"
    signals["lte_multi_ca_scell_sig_info"] = "-90,-10,9"
    signals["wan_lte_ca"] = "ca_activated"
    signals["net_select_mode"] = "LTE_AND_5G"
    let stale = signals.merging(["network_type":"LTE+","net_select_mode":"WL_AND_5G"]) { $1 }
    precondition(BandAudit.active(RadioSnapshot(fields:stale),nr:true).isEmpty)
    precondition(SignalSample(fields:stale,date:t).nrRSRP == nil)
    precondition(GameContext(stale)?.carriers.allSatisfy { !$0.contains("/n") } == true)
    var partial = signals
    partial["Z5g_rsrp"] = nil
    let a = GameRecord(kind:.icmp,context:GameContext(partial),label:"one",samples:[22])
    partial["nr5g_pci"] = "22"
    let b = GameRecord(kind:.icmp,context:GameContext(partial),label:"two",samples:[23])
    precondition(!a.comparable(b) && a.ranked([a,b]).isEmpty && b.samples.count == 1)
    var broken = signals
    broken["Z5g_rsrq"] = "-7"
    precondition(MeasuredCell.current(broken).first(where:{$0.nr})?.metrics[.rsrq] == nil)
    for key in ["wan_active_channel","nr5g_action_channel"] {
        broken = signals
        broken[key] = "9999999"
        precondition(RadioSnapshot(fields:broken).dual != .active && GameContext(broken) == nil)
        precondition(!CellRow.rows(MeasuredCell.current(broken)).contains { $0.channel == 9999999 })
    }
    broken = signals
    broken["lte_multi_ca_scell_info"] = "1,31,1,3,9999999,15"
    precondition(RadioSnapshot(fields:broken).secondary.isEmpty)
    precondition(GameContext(broken) == nil)
    precondition(AdvancedCommand.lteCell(500,1300,false).readback(["lte_pci_lock":"500","lte_earfcn_lock":"1300"]).contains("مطابق"))
    for text in ["/* goformId:'LTE_LOCK_CELL_SET' */","// goformId='LTE_LOCK_CELL_SET'","let note = 'LTE_LOCK_CELL_SET'","LTE_LOCK_CELL_SET"] {
        precondition(!RouterCapabilities.from(service:text,config:"").lteCell)
    }
    // A bare goformId never proves the LTE cell lock; only a wrapper
    // forwarding both lock fields does, as in the reference service.js.
    precondition(!RouterCapabilities.from(service:"function lock(){return {goformId:'LTE_LOCK_CELL_SET'}}",config:"").lteCell)
    precondition(RouterCapabilities.from(service:"function lock(e){return {isTest:ci,goformId:'LTE_LOCK_CELL_SET',lte_pci_lock:e.lte_pci_lock,lte_earfcn_lock:e.lte_earfcn_lock}}",config:"").lteCell)
    // WAN needs both commands proven; the reference builders set
    // n.isTest=ci,n.notCallback=!0 before n.goformId.
    let wanConnect = "function c(e,t){var n={};return n.isTest=ci,n.notCallback=!0,n.goformId='CONNECT_NETWORK',n}"
    let wanDisconnect = "function d(e,t){var n={};return n.isTest=ci,n.notCallback=!0,n.goformId='DISCONNECT_NETWORK',n}"
    precondition(!RouterCapabilities.from(service:wanConnect,config:"").wan)
    precondition(!RouterCapabilities.from(service:wanDisconnect,config:"").wan)
    precondition(RouterCapabilities.from(service:wanConnect + wanDisconnect,config:"").wan)
    // Literal reference wrappers from the owner's service.js: static
    // builder, success handler, ppp_status poller, callback capture,
    // dispatcher. The complex tail must not leave WAN dead.
    let wanRealConnect = #"function N(){function e(e,t){var n={};return n.isTest=ci,n.notCallback=!0,n.goformId="CONNECT_NETWORK",n}function t(e){"success"==e.result?(_=(new Date).getTime(),U(n)):r({result:!1})}function n(e){"ppp_connecting"==e.ppp_status?pi.connectStatus="ppp_connecting":checkConnectedStatus(e.ppp_status)?(B(n),pi.connectStatus="ppp_connected",r({result:!0,status:pi.connectStatus})):(new Date).getTime()-_<1e4?pi.connectStatus="ppp_connecting":(B(n),r({result:!1}))}var r=arguments[1],_=0;return s(arguments,{},e,t,null,!0)}"#
    let wanRealDisconnect = #"function D(){function e(e,t){var n={};return n.isTest=ci,n.notCallback=!0,n.goformId="DISCONNECT_NETWORK",n}function t(e){"success"==e.result?(_=(new Date).getTime(),U(n)):r({result:!1})}function n(e){"ppp_disconnecting"==e.ppp_status?pi.connectStatus="ppp_disconnecting":"ppp_disconnected"==e.ppp_status?(B(n),pi.connectStatus="ppp_disconnected",r({result:!0,status:pi.connectStatus})):(new Date).getTime()-_<1e4?pi.connectStatus="ppp_connecting":(B(n),r({result:!1}))}var r=arguments[1],_=0;return s(arguments,{},e,t,null,!0)}"#
    precondition(RouterCapabilities.from(service:wanRealConnect + wanRealDisconnect,config:"").wan)
    precondition(!RouterCapabilities.from(service:wanRealConnect,config:"").wan)
    precondition(!RouterCapabilities.from(service:wanRealDisconnect,config:"").wan)
    // Swapped poller status, a second goformId in the tail, and a
    // dispatcher that does not pass the builder prove nothing.
    let wanSwapped = wanRealConnect.replacingOccurrences(of:"ppp_connected",with:"ppp_disconnected")
    precondition(!RouterCapabilities.from(service:wanSwapped + wanRealDisconnect,config:"").wan)
    let wanExtra = wanRealConnect.replacingOccurrences(of:"U(n)",with:"U(n),x.goformId='OTHER'")
    precondition(!RouterCapabilities.from(service:wanExtra + wanRealDisconnect,config:"").wan)
    let wanWrongDispatch = wanRealConnect.replacingOccurrences(of:"{},e,t,null",with:"{},n,t,null")
    precondition(!RouterCapabilities.from(service:wanWrongDispatch + wanRealDisconnect,config:"").wan)
    precondition(AdvancedCommand.wan(false).readback(["ppp_status":"ppp_disconnected"]).contains("مطابق"))
    precondition(AdvancedCommand.wan(false).readback(["ppp_status":"ppp_disconnecting"]) == unknown)
    precondition(!AdvancedCommand.wan(true).warning.contains("توقيع أخرى"))
    precondition(!AdvancedCommand.mode(.lte).warning.contains("توقيع أخرى"))
    precondition(!RouterCapabilities.from(service:"obj.goformId = 'APN_PROC_EX' /* binding */;",config:"").dns)
    for expression in ["'APN_PROC_EX' + '_V2'","'APN_PROC_EX'.concat('_V2')","'APN_PROC_EX'\n+ '_V2'"] {
        precondition(!RouterCapabilities.from(service:"obj.goformId = " + expression + ";",config:"").dns)
    }
    let legacyWCDMA = signals.merging(["network_type":"WCDMA"]) { _, new in new }
    precondition(BandAudit.active(RadioSnapshot(fields:legacyWCDMA),nr:false).isEmpty)
    precondition(CellRow.rows(MeasuredCell.current(legacyWCDMA)).isEmpty)
    precondition(SignalSample(fields:legacyWCDMA,date:t).lteRSRP == nil)
    let partialLTE = ["network_type":"LTE","net_select":"Only_LTE","wan_active_channel":"1300",
                      "lte_pci":"1e","lte_rsrp":"-92","lte_snr":"11"]
    let sample = SignalSample(fields:partialLTE,date:t)
    precondition(sample.lteRSRP == -92 && sample.lteSINR == 11)
    let observed = CellRow.rows(MeasuredCell.current(partialLTE))
    precondition(observed.count == 1 && observed.first?.band == nil)
    precondition(GameContext(partialLTE) == nil)
    let cells = MeasuredCell.current(signals)
    precondition(Set(cells.map(\.id)).count == 4)
    precondition(cells[0].metrics[.rssi] == -61 && cells[0].metrics[.sinr] == nil)
    precondition(cells[1].metrics[.rsrq] == -15 && cells[1].bandwidth == nil)
    // One signal record for two secondaries cannot be attributed
    // safely, so both stay blank rather than guessing positionally.
    precondition(cells[2].metrics[.rsrp] == nil && cells[2].metrics[.sinr] == nil)
    precondition(cells[3].metrics[.rsrp] == nil && cells[3].metrics[.sinr] == nil)
    // Real-firmware shape from the device report: B1 + B3 CA + n77 NSA,
    // while the three configured-mode fields disagree with each other.
    // Readings, bands and neighbours must stay visible; write-side mode
    // certainty (GameContext, dual) must not be weakened.
    let reported = ["network_type":"ENDC","net_select":"WL_AND_5G","net_select_mode":"LTE_AND_5G",
                    "current_network_mode":"Only_LTE","wan_active_band":"B1","wan_active_channel":"500",
                    "lte_pci":"30","cell_id":"1c5a108","lte_ca_pcell_bandwidth":"20",
                    "lte_rsrp":"-93","lte_rsrq":"-11","lte_snr":"9","lte_rssi":"-65",
                    "wan_lte_ca":"ca_activated","lte_multi_ca_scell_info":"1,30,1,3,1450,20",
                    "lte_multi_ca_scell_sig_info":"-96,-12,7",
                    "nr5g_action_band":"n77","nr5g_action_channel":"656640","nr5g_pci":"d",
                    "Z5g_rsrp":"-98","Z5g_rsrq":"-12","Z5g_SINR":"14","Z5g_rssi":"-70",
                    "ngbr_cell_info":"1450,31,-12,-97,8;500,32,-13,-101,5"]
    let reportedRadio = RadioSnapshot(fields:reported)
    precondition(reportedRadio.modeUncertain && reportedRadio.liveLTE && reportedRadio.liveNR)
    precondition(reportedRadio.dual == .unknown && GameContext(reported) == nil)
    let reportedCells = MeasuredCell.current(reported)
    precondition(reportedCells.count == 3 && reportedCells.allSatisfy { $0.active })
    precondition(reportedCells[0].band == "B1" && reportedCells[0].metrics[.rsrp] == -93 &&
                 reportedCells[0].metrics[.sinr] == 9 && reportedCells[0].metrics[.rsrq] == -11 &&
                 reportedCells[0].metrics[.rssi] == -65)
    precondition(reportedCells[1].band == "n77" && reportedCells[1].metrics[.rsrp] == -98 &&
                 reportedCells[1].metrics[.sinr] == 14)
    precondition(reportedCells[2].band == "B3" && reportedCells[2].secondary &&
                 reportedCells[2].metrics[.rsrp] == -96 && reportedCells[2].metrics[.sinr] == 7)
    precondition(BandAudit.active(reportedRadio,nr:false) == [1,3])
    precondition(BandAudit.active(reportedRadio,nr:true) == [77])
    precondition(NeighborReading(fields:reported,at:t).state == .available)
    // The same disagreeing mode fields must not block changing bands: the
    // ENDC attachment selects the NSA mask source and dual apply stays open.
    let reportedMask = reported.merging(["lte_band_lock":"0x5","nr5g_nsa_band_lock":"77",
                                         "nr5g_sa_band_lock":"41"]) { _,new in new }
    precondition(!NRMaskReading(RadioSnapshot(fields:reportedMask)).conflictDetected)
    precondition(BandAudit.configured(RadioSnapshot(fields:reportedMask),nr:true) == [77])
    precondition(!RadioSnapshot(fields:reportedMask).modeBlocksDual)
    // Unrecognised network_type vocabulary with complete carrier evidence.
    let futureMode = reported.merging(["network_type":"FUTURE_MODE"]) { _,new in new }
    precondition(RadioSnapshot(fields:futureMode).liveLTE && RadioSnapshot(fields:futureMode).liveNR)
    precondition(MeasuredCell.current(futureMode).count == 3 && MeasuredCell.current(futureMode).allSatisfy { $0.active && !$0.metrics.isEmpty })
    // Idle secondary: reported signal visible, aggregation unconfirmed.
    let idleCA = reported.merging(["wan_lte_ca":"ca_deactivated"]) { _,new in new }
    let idleSecondary = MeasuredCell.current(idleCA).first { $0.secondary }
    precondition(idleSecondary?.active == false && idleSecondary?.metrics[.rsrp] == -96)
    // Secondary RSRP uses the primary range: -35 is reported, -25 is not.
    let strongSecondary = reported.merging(["lte_multi_ca_scell_sig_info":"-35,-12,7"]) { _,new in new }
    precondition(MeasuredCell.current(strongSecondary).first { $0.secondary }?.metrics[.rsrp] == -35)
    let implausibleSecondary = reported.merging(["lte_multi_ca_scell_sig_info":"-25,-12,7"]) { _,new in new }
    precondition(MeasuredCell.current(implausibleSecondary).first { $0.secondary }?.metrics[.rsrp] == nil)
    var log = CellLog()
    log.record(signals,at:t)
    signals["lte_rsrp"] = "-85"
    log.record(signals,at:t.addingTimeInterval(2))
    let series = log.series(cells[0],.rsrp,window:10)
    precondition(series.best == -85 && series.delta == 5 && series.points.count == 2)
    signals["lte_rsrp"] = ""
    log.record(signals,at:t.addingTimeInterval(4))
    precondition(log.series(cells[0],.rsrp,window:10).delta == nil)
    var invalid = signals
    invalid["net_select"] = "Only_LTE"
    precondition(GameContext(invalid) == nil)
    invalid = signals
    invalid["nr5g_band_mask"] = "41"
    precondition(BandAudit.configured(RadioSnapshot(fields:invalid),nr:true) == nil)
    invalid = signals
    invalid["network_type"] = "NR5G-SA"
    precondition(MeasuredCell.current(invalid).allSatisfy { $0.nr || !$0.active })
    invalid = signals
    invalid["network_type"] = "LTE"
    // Reported NR metrics stay visible while activity is unconfirmed;
    // the cell is not active, so series/rows/game context still exclude it.
    let unconfirmedNR = MeasuredCell.current(invalid).first(where:{ $0.nr })
    precondition(unconfirmedNR?.active == false && unconfirmedNR?.metrics[.rsrp] == -100 &&
                 unconfirmedNR?.metrics[.rsrq] == -15)
    precondition(!CellRow.rows(MeasuredCell.current(invalid)).contains { $0.generation == 5 })
    let before = GameContext(signals)
    precondition(before != nil)
    signals["lte_pci"] = "2a"
    precondition(before != GameContext(signals))
    precondition(GameContext([:]) == nil)
    signals["lte_rsrp"] = "-80"
    for i in 5...145 { log.record(signals,at:t.addingTimeInterval(Double(i))) }
    precondition(log.frames.count == 120 && log.series(cells[0],.rsrp,window:10).points.isEmpty)
    let interrupted = log.frames.last!.date
    log.record([:],at:interrupted.addingTimeInterval(1))
    log.record(signals,at:interrupted.addingTimeInterval(2))
    precondition(log.series(MeasuredCell.current(signals)[0],.rsrp,window:60).points.count == 1)
    let record = GameRecord(kind:.icmp,context:before,label:"desk",samples:[20,nil,30])
    let tied = GameRecord(kind:.icmp,context:before,label:"desk 2",samples:[30,nil,20])
    let tcp = GameRecord(kind:.tcp,context:before,label:"other",samples:[10,nil,20])
    let timeout = GameRecord(kind:.icmp,context:before,label:"loss",samples:[nil,nil,nil])
    precondition(record.comparable(tied) && !record.comparable(tcp))
    precondition(!record.comparable(GameRecord(kind:.icmp,context:before,label:"short",samples:[20])))
    precondition(!record.comparable(GameRecord(kind:.icmp,context:GameContext(signals),label:"other cell",samples:[20,nil,30])))
    precondition(record.ranked([record,tied,tcp,timeout]).map(\.id) == [record.id,tied.id])
    precondition(timeout.summary.failurePercent == 100 && ProbeSummary(samples:[]).failurePercent == nil)
    let encoded = try JSONEncoder().encode(record)
    let decoded = try JSONDecoder().decode(GameRecord.self,from:encoded)
    precondition(record.comparable(decoded))
    var legacy = try JSONSerialization.jsonObject(with:encoded) as! [String:Any]
    var legacyContext = legacy["context"] as! [String:Any]
    legacyContext.removeValue(forKey:"evidenceVersion")
    legacy["context"] = legacyContext
    let oldRecord = try JSONDecoder().decode(GameRecord.self,from:JSONSerialization.data(withJSONObject:legacy))
    precondition(oldRecord.samples == record.samples && !oldRecord.comparable(oldRecord))
    let router = UUID()
    for (mode,preference) in [("SA","LTE_AND_5G"),("ENDC","Only_5G")] {
        let split = ["network_type":mode,"net_select":preference,"nr5g_sa_band_lock":"77","nr5g_nsa_band_lock":"78"]
        let snapshot = RadioSnapshot(fields:split)
        precondition(BandAudit.configured(snapshot,nr:true) == nil)
        precondition(BandAudit(snapshot:snapshot,nr:true,bands:[78],automatic:false).configuration == .unknown)
        precondition(PreviousSettings(router:router,epoch:1,fields:split).nr == nil)
    }
    let backup = PreviousSettings(router:router,epoch:1,fields:["net_select":"Only_LTE","lte_band_lock":"0x5","nr5g_band_mask":"78","ppp_passwd":"private","stok":"do-not-retain"])
    precondition(backup.mode == .lte && backup.lte == [1,3] && backup.nr == [78])
    precondition(backup.matches(router,epoch:1) && !backup.matches(router,epoch:2) && !backup.matches(UUID(),epoch:1))
    precondition(!String(reflecting:backup).contains("private") && !String(reflecting:backup).contains("do-not-retain"))
    precondition(PreviousSettings(router:router,epoch:1,fields:["nr5g_band_mask":"999"]).nr == nil)
    let rows = CellRow.nearby("1400,1e,-15,-85;1300,1f,-9,-96")
    precondition(CellRow.sorted(rows,by:.rsrq,generation:4).first?.channel == 1300)
    precondition(CellRow.sorted(rows,by:.rsrp,generation:4).first?.channel == 1400)
    precondition(CellRow.sorted(rows,by:.rsrp,generation:5).isEmpty)
    let r = RadioSnapshot(fields:f)
    precondition(BandAudit(snapshot:r,nr:false,bands:[1,3],automatic:false).configuration == .matched)
    precondition(BandAudit(snapshot:r,nr:false,bands:[1,3],automatic:false).active == [3])
    precondition(BandAudit(snapshot:r,nr:false,bands:[1],automatic:false).configuration == .different)
    precondition(BandAudit(snapshot:r,nr:true,bands:[78],automatic:false).configuration == .matched)
    let unknownMode = RadioSnapshot(fields:["network_type":"LTE","nr5g_nsa_band_lock":"78","nr5g_sa_band_lock":"77"])
    precondition(BandAudit.configured(unknownMode,nr:true) == nil)
    precondition(TowerIdentity(hex:"1a2b3c4")?.sector == 196)
    precondition(TowerIdentity(hex:"XYZ") == nil)
    let mixed = NeighborCell.parse("1300,30,-11,-91;500,160,-12,-94;1300,32,-11,-92;39649,161,-8,-87;0,320,-13,-100;9210,0x1e,-9,-89;1400,1f,-10,-93")
    precondition(Set(mixed.map(\.pci)) == [30,160,32,161,320,31], "Digit-only neighbor PCIs must be decimal")
    precondition(CellRow.nearby("500,30,-11,-91").first?.band == "B1", "Identify the LTE band from downlink EARFCN")
    precondition(CellRow.nearby("0,320,-13,-100").first?.band == "B1", "EARFCN zero is valid")
    precondition(CellRow.nearby("68586,32,-13,-100").first?.band == "B71", "Extended EARFCN is supported")
    let neighbors = NeighborCell.parse("1300,1e,-11,-91;1400,1f,-12,-87;foo;1300,ffff,-9,-80")
    precondition(neighbors.count == 2 && neighbors.first?.pci == 31)
    precondition(NeighborCell(pci:504,channel:1,rsrp:nil,rsrq:nil) == nil)
    verifyNeighborReadings()
    var diagnostic = DiagnosticReport()
    for i in 0..<35 {
        diagnostic.record(.bands,i % 2 == 0 ? .checking : .match,at:Date(timeIntervalSince1970:TimeInterval(i)))
    }
    precondition(diagnostic.events.count == 32)
    diagnostic.record(.bands,.checking)
    precondition(diagnostic.events.count == 32 && diagnostic.events.first?.time == Date(timeIntervalSince1970:34))
    precondition(diagnostic.summary.contains(DiagnosticState.match.rawValue))
    precondition(!["192.168.","stok","LD","RD","AD"].contains(where:diagnostic.summary.contains))

    precondition(NetworkMode.parseModes("AUTO_MODES: [{value:'Only_LTE'},{value:\"WL_AND_5G\"},{value:'arbitrary'}]").contains(.lte))
    precondition(NetworkMode.parseModes("AUTO_MODES: []").isEmpty)
    precondition(DNSChoice(primary:"1.1.1.1",secondary:"8.8.8.8",automatic:false) != nil)
    precondition(DNSChoice(primary:"1.1.1.999",secondary:"",automatic:false) == nil)
    let dns = DNSChoice(primary:"1.1.1.1",secondary:"",automatic:false)!
    let dnsFields = ["dns_mode":"auto","prefer_dns_manual":"","standby_dns_manual":"",
                     "ipv6_dns_mode":"manual","ipv6_prefer_dns_manual":"2001:db8::1","ipv6_standby_dns_manual":""]
    let change = DNSSetting(fields:dnsFields,dns:dns)
    precondition(change?.body["goformId"] == "ROUTER_DNS_SETTING" && change?.body["dns_mode"] == "manual")
    precondition(change?.body["ipv6_dns_mode"] == "manual" && change?.body["ipv6_prefer_dns_manual"] == "2001:db8::1")
    precondition(change?.body["prefer_dns_manual"] == "1.1.1.1" && change?.body["apn_action"] == nil)
    var bad6 = dnsFields; bad6["ipv6_prefer_dns_manual"] = ":"
    precondition(DNSSetting(fields:bad6,dns:dns) == nil)
    bad6 = dnsFields; bad6["ipv6_standby_dns_manual"] = "not-an-ip"
    precondition(DNSSetting(fields:bad6,dns:dns) == nil)
    precondition(DNSSetting(fields:["wan_apn":"x"],dns:dns) == nil)
    let auto = DNSSetting(fields:dnsFields,dns:DNSChoice(primary:"",secondary:"",automatic:true)!)
    precondition(auto?.body["dns_mode"] == "auto" && auto?.body["prefer_dns_manual"] == nil)
    // Literal reference form: automatic mirrors into IPv6 and
    // carries no addresses at all.
    precondition(auto?.body["ipv6_dns_mode"] == "auto" && auto?.body["ipv6_prefer_dns_manual"] == nil)
    // Manual IPv4 with IPv6 auto: the IPv4 pair must be sent, the
    // reported IPv6 mode and pair preserved unchanged.
    var auto6 = dnsFields
    auto6["ipv6_dns_mode"] = "auto"; auto6["ipv6_prefer_dns_manual"] = ""; auto6["ipv6_standby_dns_manual"] = ""
    // Manual mirrors into IPv6 too, so an empty reported IPv6 pair
    // refuses the write instead of blanking IPv6 DNS.
    precondition(DNSSetting(fields:auto6,dns:dns) == nil)
    var stale6 = auto6; stale6["ipv6_prefer_dns_manual"] = "2001:db8::2"
    precondition(DNSSetting(fields:stale6,dns:dns)?.body["ipv6_prefer_dns_manual"] == "2001:db8::2")
    var badAuto6 = auto6; badAuto6["ipv6_standby_dns_manual"] = "not-an-ip"
    precondition(DNSSetting(fields:badAuto6,dns:dns) == nil)
    precondition(RouterFieldText.dnsBadge(["dns_mode":"auto","prefer_dns_manual":"1.1.1.1"]) == "DNS تلقائي")
    precondition(RouterFieldText.dnsBadge(["dns_mode":"manual","prefer_dns_manual":""])?.contains("غير مبلّغ") == true)
    precondition(RouterFieldText.dnsBadge(["dns_mode":"manual","prefer_dns_manual":"1.1.1.1"]) == "الحالي: 1.1.1.1")
    precondition(RouterFieldText.dnsBadge([:]) == nil)
    precondition(RouterFieldText.provider(["network_provider_fullname":"  ","network_provider":"STC"]) == "STC")
    precondition(RouterFieldText.provider(["network_provider_fullname":"","network_provider":" "]) == nil)
    precondition(RouterFieldText.provider(["network_provider":"\u{202E}STC\u{0007}"]) == "STC")
    precondition(RouterFieldText.displayText("\u{2066}\u{202A}") == nil)
    precondition(RouterFieldText.displayText(String(repeating:"x",count:150))?.count == 100)
    precondition(RouterFieldText.temperature("45") == "45 °C")
    precondition(RouterFieldText.temperature("hot") == nil && RouterFieldText.temperature("999") == nil)
    precondition(RouterFieldText.temperature("") == nil && RouterFieldText.temperature(nil) == nil)
    // The real reference wrapper proves DNS; invented shapes do not.
    let oi = "function oi(){function e(e,t){var n={isTest:ci,goformId:'ROUTER_DNS_SETTING',dns_mode:e.dns_mode,ipv6_dns_mode:e.dns_mode};return 'manual'==e.dns_mode&&(n.prefer_dns_manual=e.prefer_dns_manual,n.standby_dns_manual=e.standby_dns_manual,n.ipv6_prefer_dns_manual=e.ipv6_prefer_dns_manual,n.ipv6_standby_dns_manual=e.ipv6_standby_dns_manual),n}function t(e){return e&&'success'==e.result?e:ui}return s(arguments,{},e,t,null,!0)}"
    precondition(RouterCapabilities.from(service:oi,config:"").dns)
    precondition(!RouterCapabilities.from(service:"function f(){return {goformId:'ROUTER_DNS_SETTING'}}",config:"").dns)
    precondition(!RouterCapabilities.from(service:oi.replacingOccurrences(of:"e.standby_dns_manual",with:"e.prefer_dns_manual"),config:"").dns)
    precondition(!RouterCapabilities.from(service:oi.replacingOccurrences(of:"'manual'",with:"'auto'"),config:"").dns)
    // Bridge pass-through proves nothing; NR cell lock stays absent.
    let rn = "function rn(e,n){function r(e){return t.extend({isTest:ci,goformId:'OPERATION_MODE'},e)}function _(e){return e&&'success'==e.result?e:ui}return s(arguments,{},r,_,null,!0)}"
    precondition(!RouterCapabilities.from(service:rn,config:"var cfg={bridge:'LTE_BRIDGE'};").bridge)
    precondition(!RouterCapabilities.from(service:rn,config:"").nrCell)
    // Unchanged generations are never resent; unknown masks are.
    let configured = ["lte_band_lock":"0x5","nr5g_nsa_band_lock":"77,78","net_select":"LTE_AND_5G"]
    precondition(BandChoice(values:[1,3]).matchesConfigured(nr:false,fields:configured))
    precondition(!BandChoice(values:[1]).matchesConfigured(nr:false,fields:configured))
    precondition(BandChoice(values:[77,78]).matchesConfigured(nr:true,fields:configured))
    precondition(!BandChoice(values:[77,78]).matchesConfigured(nr:true,fields:[:]))
    precondition(!BandChoice.auto.matchesConfigured(nr:true,fields:configured))
    precondition(RouterProtocol.unverifiedNRBands == [40])
    precondition(!RouterCapabilities.from(service:"function build0(){return {goformId:'LTE_LOCK_CELL_SET'}}function build1(){return {goformId:'NR5G_LOCK_CELL_SET'}}function build2(){return {goformId:'OPERATION_MODE'}}",config:"AUTO_MODES: [{value:'Only_LTE'}]").nrCell)
    precondition(RouterCapabilities.from(service:"function build1(e){return {isTest:ci,goformId:'NR5G_LOCK_CELL_SET',nr5g_cell_lock:e.nr5g_cell_lock}}",config:"").nrCell)
    // The documented modes are earned only by the forwarding wrapper,
    // never by the word strBearerPreference appearing elsewhere, and a
    // bare WAN goformId without its static fields proves nothing.
    precondition(RouterCapabilities.from(service:"var strBearerPreference=1;function a(){return {goformId:'SET_BEARER_PREFERENCE'}}",config:"").modes.isEmpty)
    precondition(!RouterCapabilities.from(service:"function a(){return {goformId:'CONNECT_NETWORK',extra:1}}function b(){return {goformId:'DISCONNECT_NETWORK',extra:1}}",config:"").wan)
    precondition(RouterCapabilities.from(service:"function a(){return {goformId:'CONNECT_NETWORK',isTest:ci,notCallback:true}}function b(){return {goformId:'DISCONNECT_NETWORK',isTest:ci,notCallback:true}}",config:"").wan)
    precondition(!RouterCapabilities.from(service:"<!-- function(){function a(){return {goformId:'REBOOT_DEVICE'}}return a}",config:"").reboot)
    let request = ICMPEchoPacket.request(sequence:7,nonce:0x123456789abcdef0)
    precondition(request.count == 16 && ICMPEchoPacket.checksum(request) == 0)
    var reply = request
    reply[0] = 0; reply[2] = 0; reply[3] = 0
    let check = ICMPEchoPacket.checksum(reply)
    reply[2] = UInt8(check >> 8); reply[3] = UInt8(truncatingIfNeeded:check)
    precondition(ICMPEchoPacket.matches(reply,request:request))
    var header = [UInt8](repeating:0,count:20); header[0] = 0x45; header[9] = 1
    precondition(ICMPEchoPacket.matches(header + reply,request:request))
    reply[15] ^= 1
    precondition(!ICMPEchoPacket.matches(reply,request:request))
    let probe = ProbeSummary(samples:[20,nil,30,40])
    precondition(probe.average == 30 && probe.failurePercent == 25 && probe.jitter == 10)
    print("Advanced model checks passed")
}

private actor AdvancedFixture {
    var posts: [[String:String]] = []
    var tokens = 0
    var failActivate = false
    var failSave = false
    var incompleteAPN = false
    init(failSave:Bool = false,incompleteAPN:Bool = false,failActivate:Bool = false) { self.failActivate = failActivate; self.failSave = failSave; self.incompleteAPN = incompleteAPN }
    func respond(_ req:URLRequest) throws -> (Data,URLResponse) {
        let url = req.url!
        precondition(url.host == "192.168.0.1" && url.scheme == "http")
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let cmd = query.first(where:{$0.name == "cmd"})?.value ?? ""
        var headers = [String:String]()
        var result:[String:String] = [:]
        if url.path.hasSuffix("/js/service.js") {
            return (Data("function build0(){return {goformId:'SET_BEARER_PREFERENCE'}}function build1(e){return {isTest:ci,goformId:'LTE_LOCK_CELL_SET',lte_pci_lock:e.lte_pci_lock,lte_earfcn_lock:e.lte_earfcn_lock}}function build2(e){return {isTest:ci,goformId:'NR5G_LOCK_CELL_SET',nr5g_cell_lock:e.nr5g_cell_lock}}function build3(e){var n={isTest:ci,goformId:'ROUTER_DNS_SETTING',dns_mode:e.dns_mode,ipv6_dns_mode:e.dns_mode};return 'manual'==e.dns_mode&&(n.prefer_dns_manual=e.prefer_dns_manual,n.standby_dns_manual=e.standby_dns_manual,n.ipv6_prefer_dns_manual=e.ipv6_prefer_dns_manual,n.ipv6_standby_dns_manual=e.ipv6_standby_dns_manual),n}function build4(e,t){var n={};return n.isTest=ci,n.notCallback=!0,n.goformId='CONNECT_NETWORK',n}function build5(e){var n={};return n.isTest=ci,n.goformId='OPERATION_MODE',n}function build6(){return {goformId:'REBOOT_DEVICE'}}function build7(e,t){var n={};return n.isTest=ci,n.notCallback=!0,n.goformId='DISCONNECT_NETWORK',n}".utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!)
        }
        if url.path.hasSuffix("/js/config/config.js") {
            return (Data("AUTO_MODES: [{value:'Only_LTE'},{value:'WL_AND_5G'}]".utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!)
        }
        if cmd == "LD" { result = ["LD":"TEST-CHALLENGE"] }
        else if req.httpMethod == "POST" && String(decoding:req.httpBody ?? Data(),as:UTF8.self).contains("goformId=LOGIN") {
            result = ["result":"4"]; headers["Set-Cookie"] = "stok=sample; Path=/; HttpOnly"
        } else if cmd == "RD" {
            precondition(!query.contains(where:{$0.name == "multi_data"}) && query.contains(where:{$0.name == "_"}))
            result = ["RD":"C"]
        } else if cmd.hasPrefix("hardware_version,") { result = B11.info }
        else if cmd.hasPrefix("wa_inner_version,") { tokens += 1; result = ["wa_inner_version":B11.info["wa_inner_version"]!,"cr_version":"B"] }
        else if cmd.hasPrefix("dns_mode,") {
            result = incompleteAPN ? ["dns_mode":"auto"] : ["dns_mode":"auto","prefer_dns_manual":"","standby_dns_manual":"","ipv6_dns_mode":"manual","ipv6_prefer_dns_manual":"2001:db8::1","ipv6_standby_dns_manual":""]
        } else if req.httpMethod == "POST" {
            var c = URLComponents()
            c.percentEncodedQuery = String(decoding:req.httpBody ?? Data(),as:UTF8.self)
            let body = Dictionary(uniqueKeysWithValues:(c.queryItems ?? []).map{($0.name,$0.value ?? "")})
            precondition(body["AD"] == RouterProtocol.actionToken(inner:B11.info["wa_inner_version"]!,firmware:"B",rd:"C"))
            // LOGOUT is session teardown sent by store.disconnect(),
            // not a settings command: a blocked command may already
            // have consumed a token read without posting, so the
            // token/post pairing below does not hold for it, and it
            // must not pollute the command post counts asserted by
            // the scenarios. Its AD is still verified above.
            if body["goformId"] == "LOGOUT" {
                result = ["result":"success"]
                return (try JSONSerialization.data(withJSONObject:result), HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:headers)!)
            }
            precondition(tokens == posts.count + 1)
            posts.append(body)
            if failActivate && body["goformId"] == "ROUTER_DNS_SETTING" { throw URLError(.timedOut) }
            result = ["result":failSave && body["goformId"] == "ROUTER_DNS_SETTING" ? "failure" : "success"]
        } else if cmd.hasPrefix("lte_pci,") {
            result = ["network_type":"LTE","wan_active_band":"B3","loginfo":"ok","lte_rsrp":"-91"]
        }
        return (try JSONSerialization.data(withJSONObject:result), HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:headers)!)
    }
}

@MainActor func verifyAdvancedTransport() async throws {
    let fixture = AdvancedFixture()
    let api = try RouterAPI(address:"192.168.0.1")
    await api.simulate { try await fixture.respond($0) }
    try await api.login(password:"test-password")
    _ = try await api.info()
    do { try await api.setNetworkMode(.lte); preconditionFailure("unverified command sent") } catch RouterError.unsupported {}
    let caps = try await api.discoverCapabilities()
    precondition(caps.modes.contains(.lte) && !caps.modes.contains(.sa) && caps.lteCell && caps.nrCell && caps.wan && caps.dns && !caps.bridge && caps.reboot)
    do { try await api.setLTE([3],auto:false); preconditionFailure("unadvertised band command") } catch RouterError.unsupported {}
    do { try await api.setNetworkMode(.lte); preconditionFailure("no write authorization") } catch RouterError.staleReading {}
    let confirmed = try await api.status()
    await api.authorize(reading:Date().addingTimeInterval(-32),context:confirmed) { true }
    do { try await api.setNetworkMode(.lte); preconditionFailure("expired write authorization") } catch RouterError.staleReading {}
    await api.authorize(reading:Date(),context:confirmed) { true }
    try await api.setNetworkMode(.lte)
    do { try await api.setNetworkMode(.sa); preconditionFailure("unadvertised mode sent") } catch RouterError.unsupported {}
    try await api.setLTECell(pci:30,channel:1300,clear:false)
    do { try await api.setLTECell(pci:999,channel:1300,clear:false); preconditionFailure("invalid cell sent") } catch RouterError.invalidConfiguration {}
    try await api.setLTECell(pci:0,channel:0,clear:true)
    try await api.setNRCell(pci:31,channel:640000,band:78,scs:30,clear:false)
    try await api.setNRCell(pci:0,channel:0,band:0,scs:0,clear:true)
    let dns = DNSChoice(primary:"1.1.1.1",secondary:"1.0.0.1",automatic:false)!
    try await api.setDNS(dns) { true }
    try await api.connectWAN(false)
    try await api.connectWAN(true)
    do { try await api.setBridge(true); preconditionFailure("unproven bridge sent") } catch RouterError.unsupported {}
    try await api.reboot()
    let posts = await fixture.posts
    precondition(posts.count == 9)
    precondition(posts[0]["BearerPreference"] == "Only_LTE")
    precondition(posts[1]["lte_pci_lock"] == "30" && posts[2]["lte_pci_lock"] == "0")
    precondition(posts[3]["nr5g_cell_lock"] == "31,640000,78,30")
    precondition(posts[4]["nr5g_cell_lock"] == "0,0,0,0")
    precondition(posts[5]["goformId"] == "ROUTER_DNS_SETTING" && posts[5]["prefer_dns_manual"] == "1.1.1.1" && posts[5]["ipv6_prefer_dns_manual"] == "2001:db8::1" && posts[5]["apn_action"] == nil)
    precondition(posts[6]["goformId"] == "DISCONNECT_NETWORK" && posts[7]["goformId"] == "CONNECT_NETWORK" && posts[6]["wan_call_action"] == nil && posts[7]["wan_call_action"] == nil && posts[6]["notCallback"] == "true" && posts[7]["notCallback"] == "true")
    precondition(posts[8]["goformId"] == "REBOOT_DEVICE")
    await api.disconnect()
    for i in 0...3 {
        let f = AdvancedFixture(failSave:i == 0,incompleteAPN:i == 1,failActivate:i == 3)
        let a = try RouterAPI(address:"192.168.0.1")
        await a.simulate { try await f.respond($0) }
        try await a.login(password:"test-password")
        _ = try await a.info()
        _ = try await a.discoverCapabilities()
        let confirmed = try await a.status()
        await a.authorize(reading:Date(),context:confirmed) { true }
        do { try await a.setDNS(dns) { i != 2 }; preconditionFailure("unexpected DNS success") } catch {}
        let count = await f.posts.count
        precondition(count == (i == 0 || i == 3 ? 1 : 0))
        await a.disconnect()
    }
    print("Advanced transport checks passed (9 accepted command fixtures, bridge blocked, 4 blocked or failed DNS flows)")
}

@MainActor func verifyProfileSafety() async throws {
    // DNS is one ROUTER_DNS_SETTING post preserving the reported IPv6
    // pair; malformed IPv6 values and session expiry block it entirely.
    for example in ["complete","primary6","backup6","expiredProfile","expiredBeforePost","composite"] {
        let fixture = AdvancedFixture()
        let api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { req in
            let reply = try await fixture.respond(req)
            if example == "composite", req.url?.path.hasSuffix("/js/service.js") == true {
                return (Data("obj.goformId = 'ROUTER_DNS_SETTING' /* joined */ + '_V2'; obj.goformId = 'LTE_LOCK_CELL_SET' + '_EX';".utf8),reply.1)
            }
            let cmd = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{ $0.name == "cmd" })?.value ?? ""
            if cmd.hasPrefix("wa_inner_version,"), example == "expiredBeforePost" {
                var message = try JSONDecoder().decode([String:String].self,from:reply.0)
                message["loginfo"] = " NO "
                return (try JSONEncoder().encode(message),reply.1)
            }
            guard cmd.hasPrefix("dns_mode,") else { return reply }
            var f = try JSONDecoder().decode([String:String].self,from:reply.0)
            switch example {
            case "primary6": f["ipv6_prefer_dns_manual"] = ":"
            case "backup6": f["ipv6_standby_dns_manual"] = "not-an-ip"
            case "expiredProfile": f["loginfo"] = " NO "
            default: break
            }
            return (try JSONEncoder().encode(f),reply.1)
        }
        let store = RouterStore()
        try await api.login(password:"test-password")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        await store.discoverAdvanced()
        let dns = DNSChoice(primary:"1.1.1.1",secondary:"",automatic:false)!
        await store.applyAdvanced(.dns(dns),router:store.connected!.id,confirmedEpoch:store.epoch)
        let sent = await fixture.posts
        if example == "composite" { precondition(!store.capabilities.dns && !store.capabilities.lteCell) }
        if example == "complete" {
            precondition(sent.count == 1 && sent[0]["goformId"] == "ROUTER_DNS_SETTING")
            precondition(sent[0]["prefer_dns_manual"] == "1.1.1.1" && sent[0]["ipv6_prefer_dns_manual"] == "2001:db8::1")
            precondition(sent[0]["apn_action"] == nil && sent[0]["ppp_passwd"] == nil)
        } else { precondition(sent.isEmpty,"unsafe DNS flow: \(example)") }
        if example.hasPrefix("expired") {
            _ = try await api.status()
            let recoveredSession = await api.hasSession()
            precondition(recoveredSession)
        }
        await store.disconnect()
    }
    print("DNS store: single direct post, IPv6 preserved, malformed IPv6 and expiry blocked")
}

@MainActor func verifyStaleLTEConfirmation() async throws {
    let fixture = AdvancedFixture()
    let api = try RouterAPI(address:"192.168.0.1")
    await api.simulate { try await fixture.respond($0) }
    try await api.login(password:"test-password")
    let info = try await api.info(), fields = try await api.status()
    let store = RouterStore()
    let observed = fields.merging(["wan_active_channel":"1300","lte_pci":"1e"]) { _,new in new }
    store.useSimulation(api,info:info,snapshot:observed)
    await store.discoverAdvanced()
    store.stopPolling()
    store.fields = observed
    let pending = CellRow.rows(MeasuredCell.current(store.fields)).first!
    let router = store.connected!.id, epoch = store.epoch
    store.fields["network_type"] = "WCDMA"
    // The current-row UI must not offer a fresh confirmation for cached LTE fields.
    precondition(CellRow.rows(MeasuredCell.current(store.fields)).isEmpty)
    let command = AdvancedCommand.lteCell(pending.pci!,pending.channel!,false)
    await store.applyAdvanced(command,router:router,confirmedEpoch:epoch,observedLTE:pending.id)
    let stalePosts = await fixture.posts
    precondition(stalePosts.isEmpty && store.advancedResult.contains("تغيّرت قراءة الخلية"))
    store.stopPolling()
    store.fields = observed
    await store.applyAdvanced(command,router:router,confirmedEpoch:epoch,observedLTE:pending.id)
    let confirmed = await fixture.posts
    precondition(confirmed.count == 1 && confirmed.first?["goformId"] == "LTE_LOCK_CELL_SET")
    await store.disconnect()
    print("LTE store: stale observed row blocked, current observed row accepted")
}


private func verifyNeighborReadings() {
    for (channel,band) in [(0,"B1"),(599,"B1"),(600,"B2"),(1300,"B3"),(9210,"B28"),
                           (9659,"B28"),(38650,"B40"),(39649,"B40"),(39650,"B41"),(68586,"B71"),(68935,"B71")] {
        precondition(NeighborCell(pci:0,channel:channel,rsrp:nil,rsrq:nil)?.band == band)
    }
    precondition(NeighborCell(pci:0,channel:5009,rsrp:nil,rsrq:nil)?.band == nil)
    precondition(NeighborCell(pci:0,channel:262143,rsrp:nil,rsrq:nil)?.band == nil)
    precondition(!RadioNumber.ltePCIIsUnambiguous("30") && RadioNumber.ltePCIIsUnambiguous("0x30"))
    // PCI radix ambiguity blocks locking only: measurements stay visible.
    let ambiguous = NeighborCell.parse("500,160,-12,-94")
    precondition(ambiguous.count == 1 && ambiguous[0].pciRadixAmbiguous && !ambiguous[0].hasUnverifiedFormat)
    precondition(!ambiguous[0].isLockable)
    precondition(CellRow.nearby(ambiguous)[0].metrics[.rsrp] == -94
                 && CellRow.nearby(ambiguous)[0].metrics[.rsrq] == -12)
    let unambiguous = NeighborCell.parse("500,a0,-12,-94")
    precondition(unambiguous.count == 1 && !unambiguous[0].pciRadixAmbiguous
                 && !unambiguous[0].hasUnverifiedFormat && unambiguous[0].isLockable)
    // Ambiguity plus a broken wire format keeps both flags and suppresses metrics.
    let bothFlags = NeighborCell.parse("500,160,-12,-94,NR")
    precondition(bothFlags.count == 1 && bothFlags[0].pciRadixAmbiguous && bothFlags[0].hasUnverifiedFormat)
    precondition(!bothFlags[0].isLockable && CellRow.nearby(bothFlags)[0].metrics.isEmpty)
    // Duplicate rows for one identity merge each flag with OR, in either order.
    for raw in ["500,a0,-10,-90;500,160,-11,-91", "500,160,-10,-90;500,a0,-11,-91"] {
        let merged = NeighborCell.parse(raw)
        precondition(merged.count == 1 && merged[0].pciRadixAmbiguous && !merged[0].hasUnverifiedFormat)
        precondition(!merged[0].isLockable && CellRow.nearby(merged)[0].metrics[.rsrp] == -91)
    }
    for raw in ["500,a0,-10,-90;500,a0,-11,-91,NR", "500,a0,-10,-90,NR;500,a0,-11,-91"] {
        let merged = NeighborCell.parse(raw)
        precondition(merged.count == 1 && !merged[0].pciRadixAmbiguous && merged[0].hasUnverifiedFormat)
        precondition(!merged[0].isLockable && CellRow.nearby(merged)[0].metrics.isEmpty)
    }
    precondition(NeighborCell.parse("1300,504,-10,-85;1300,+12,-9,-86").isEmpty)
    let now = Date(timeIntervalSince1970:1_700_000_000)
    let serving = ["network_type":"LTE","lte_pci":"1e","wan_active_channel":"1300"]
    func sample(_ raw:String?, _ offset:TimeInterval = 0, _ fields:[String:String]? = nil) -> NeighborReading {
        var data = fields ?? serving
        data["ngbr_cell_info"] = raw
        return NeighborReading(fields:data,at:now.addingTimeInterval(offset))
    }
    precondition(sample(nil).state == .notReported)
    precondition(sample(" ").state == .empty)
    precondition(sample("response incomplete").state == .unrecognized)
    precondition(sample("1300,30,-10,-93").state == .servingOnly)
    precondition(sample("1300,30,-10,-93",0,["network_type":"SA","wan_active_channel":"1300"]).state == .noLTE)
    precondition(sample("1300,30,-10,-93",0,["network_type":"5G","wan_active_channel":"1300"]).state == .unavailable)
    precondition(sample("1300,48,-11,-94",0,["network_type":"LTE","lte_pci":"30","wan_active_channel":"1300"]).state == .unknownServing)
    let first = sample("1300,30,-10,-93;500,160,-12,-89,19")
    precondition(first.state == .available && first.cells.map(\.pci) == [160])
    precondition(!first.isFresh(at:now.addingTimeInterval(11)))
    let aggregated = serving.merging(["wan_lte_ca":"ca_activated","lte_multi_ca_scell_info":"1,36,1,1,500,20"]) { _, new in new }
    let secondary = sample("1300,30,-10,-90;500,36,-10,-90;500,54,-10,-91;500,160,-11,-92",0,aggregated)
    let excludesActiveCarriers = secondary.cells.map(\.pci) == [160] && secondary.state == .unknownServing
    print("Neighbor active carrier exclusion: \(excludesActiveCarriers)")
    precondition(excludesActiveCarriers,"Active and possible secondary identities leaked into neighbors")
    let row = CellRow.nearby(first.cells).first
    precondition(row?.metrics[.sinr] == nil && row?.metrics[.rssi] == nil)
    var log = NeighborLog()
    log.record(first)
    log.record(sample("500,160,-10,-95",5))
    log.record(sample("1300,30,-10,-85",10))
    precondition(log.entries.count == 1)
    precondition(log.entries[0].first == now && log.entries[0].last == now.addingTimeInterval(5))
    precondition(log.entries[0].bestRSRP == -89 && log.entries[0].bestRSRQ == -10)
    print("LTE neighbor decoding, source state, separation and history checks passed")
}

// Regression tests from the independent Build 15 review. Only the mock transport
// sees a confirmed request. Successful synthetic replies expose unintended writes.
private actor ReviewWire {
    let backend = AdvancedFixture()
    let name:String, service:String, config:String
    var paths = [String]()
    init(_ name:String,_ service:String,_ config:String) {
        self.name = name; self.service = service; self.config = config
    }
    func respond(_ request:URLRequest) async throws -> (Data,URLResponse) {
        let url = request.url!, path = url.path
        func reply(_ text:String,_ status:Int = 200,_ mime:String = "application/javascript") -> (Data,URLResponse) {
            (Data(text.utf8),HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:["Content-Type":mime])!)
        }
        let logout = #"{"loginfo":" NO "}"#
        if path.hasPrefix("/js/") {
            precondition(request.httpMethod == "GET")
            paths.append(path)
            switch path {
            case "/js/service.js":
                if name == "auto403" { return reply("",403) }
                if name == "autoJSON" || name == "logoutService" { return reply(logout,200,"application/json") }
                return reply(service)
            case "/js/config/config.js":
                if name == "logoutConfig" { return reply(logout,200,"text/plain") }
                return reply(config)
            case "/js/config/old/config.js": return reply("AUTO_MODES:[{value:'Only_LTE'}]")
            case "/js/config/new/config.js": return reply("AUTO_MODES:[{value:'Only_5G'}]")
            case "/js/main.js" where ["autoJSON","logoutService"].contains(name): return reply(B11.service)
            default: return reply("",404)
            }
        }
        if url.absoluteString.contains("wa_inner_version") && !url.absoluteString.contains("hardware_version") {
            if name == "keys403" { return reply("",403) }
            if name == "keysNo" { return reply(logout,200,"application/json") }
        }
        return try await backend.respond(request)
    }
}

@MainActor func verifyReview15() async throws {
    var failures = [String]()
    let mode = "var mode={goformId:'SET_BEARER_PREFERENCE'};"
    let list = "var c={AUTO_MODES:[{value:'Only_LTE'}]};"
    let dns = AdvancedCommand.dns(DNSChoice(primary:"1.1.1.1",secondary:"",automatic:false)!)
    let bridge = "function f(e){return {isTest:ci,goformId:'OPERATION_MODE',opMode:e.opMode,ethernet_port_specified:e.ethernet_port_specified}}"
    let native = B11.prefix + B11.service
    let epochs = ["auto403","autoJSON","logoutService","logoutConfig","keys403","keysNo"]
    var cases:[(String,String,String,AdvancedCommand?,Int)] = [
        ("ASI-object","function f(){return\n{goformId:'REBOOT_DEVICE'}}","",.reboot,0),
        ("ASI-paren","function f(){return \n({goformId:'REBOOT_DEVICE'})}","",.reboot,0),
        ("wrapped-change","var x=({goformId:'REBOOT_DEVICE'});x.goformId='OTHER';send(x);","",.reboot,0),
        ("deviceSpread",mode,"var cfg={DEVICE:'old',...other};",.mode(.lte),0),
        ("deviceComputed",mode,"var cfg={DEVICE:'old',['DEVICE']:'new'};",.mode(.lte),0),
        ("bridgeSpread",bridge,"var cfg={bridge:'LTE_BRIDGE',...other};",.bridge(true),0),
        ("native-name",mode,"var cfg={AUTO_MODES:[{name:'4G only',value:'Only_LTE'}]};",.mode(.lte),1),
        ("overwrite","var x={goformId:'REBOOT_DEVICE'};x.goformId='OTHER';send(x);","",.reboot,0),
        ("overwriteLTE","function f(e){var x={goformId:'BAND_SELECT',is_gw_band:0,gw_band_mask:0,is_lte_band:1,lte_band_mask:e.lte_band_mask};x.goformId='OTHER';return x;}","",nil,0),
        ("truncated",native+" function broken(","",.reboot,0),
        ("mismatch",native+" ([)]","",.reboot,0),
        ("device-comment",mode,"/* DEVICE:'old' */ var cfg={DEVICE:'new'};",.mode(.lte),0),
        ("device-key",mode,"var cfg={OTHER_DEVICE:'old',DEVICE:'new'};",.mode(.lte),0),
        ("device-string",mode,"var doc=\"DEVICE:'old'\";var cfg={DEVICE:'new'};",.mode(.lte),0),
        ("device-legit",mode,"var cfg={DEVICE:'new'};",.mode(.sa),1),
        ("duplicate",mode,"var cfg={DEVICE:'old',DEVICE:'new'};",.mode(.lte),0),
        ("dynamic",mode,"var cfg={DEVICE:'old'+suffix};",.mode(.lte),0),
        ("duplicate-value",mode,"AUTO_MODES:[{value:'Only_LTE',value:something}]",.mode(.lte),0),
        ("spread",mode,"AUTO_MODES:[{value:'Only_LTE',...userMode}]",.mode(.lte),0),
        ("mode-id","var $goformId='SET_BEARER_PREFERENCE';",list,.mode(.lte),0),
        ("lte-id","var $goformId='LTE_LOCK_CELL_SET';","",.lteCell(160,500,false),0),
        ("wan-id","var $goformId='CONNECT_NETWORK';","",.wan(false),0),
        ("dns-id","var $goformId='APN_PROC_EX';","",dns,0),
        ("dns-local","function display(){var goformId='APN_PROC_EX';return 0}","",dns,0),
        ("dns-overwrite","function f(){var x={};x.goformId='APN_PROC_EX';x.goformId='OTHER';return x}","",dns,0),
        ("dns-real","function oi(){function e(e,t){var n={isTest:ci,goformId:'ROUTER_DNS_SETTING',dns_mode:e.dns_mode,ipv6_dns_mode:e.dns_mode};return 'manual'==e.dns_mode&&(n.prefer_dns_manual=e.prefer_dns_manual,n.standby_dns_manual=e.standby_dns_manual,n.ipv6_prefer_dns_manual=e.ipv6_prefer_dns_manual,n.ipv6_standby_dns_manual=e.ipv6_standby_dns_manual),n}function t(e){return e&&'success'==e.result?e:ui}return s(arguments,{},e,t,null,!0)}","",dns,1),
        ("dns-invented","function f(e){return {isTest:ci,goformId:'APN_PROC_EX',apn_action:e.apn_action,apn_mode:e.apn_mode,pdp_type:e.pdp_type,index:e.index}}","",dns,0),
        ("bridge-off",bridge,"var cfg={LTE_BRIDGE:false};",.bridge(true),0),
        ("bridge-name",bridge,"var cfg={mode:'NO_LTE_BRIDGE'};",.bridge(true),0),
        ("bridge-on",bridge,"var cfg={bridge:'LTE_BRIDGE'};",.bridge(true),0)
    ]
    for name in epochs { cases.append((name,native,"",name.hasPrefix("auto") ? nil : .reboot,0)) }
    for (index,gap) in [" \n"," /*\nbreak*/ "," \r"," \u{2028}"," /*\u{2029}*/ "].enumerated() {
        let changed = native.replacingOccurrences(of:"return n.isTest",with:"return" + gap + "n.isTest")
        cases += [("LTE\(index)",changed,"",nil,0),("NR\(index)",changed,"",nil,0),("restart\(index)",changed,"",.reboot,0)]
    }
    for (name,service,config,command,expected) in cases {
        let wire = ReviewWire(name,service,config), api = try RouterAPI(address:"192.168.0.1"), store = RouterStore()
        await api.simulate { try await wire.respond($0) }
        try await api.login(password:"fixture")
        let details = try await api.info(), status = try await api.status()
        store.useSimulation(api,info:details,snapshot:status)
        let id = store.connected!.id, epoch = store.epoch
        if command != nil { await store.discoverAdvanced() }
        let before = await wire.backend.posts.count
        precondition(before == 0)
        // logoutService/logoutConfig lose the session during discovery
        // itself, so no reboot capability was ever proven there; only a
        // capability discovery completed (keys*) must survive recovery.
        let rebootKnown = store.capabilities.reboot
        let pathsBeforeConfirm = await wire.paths.count
        func confirm() async {
            if let command { await store.applyAdvanced(command,router:id,confirmedEpoch:epoch) }
            else {
                let draft = BandDraft(isNR:name.hasPrefix("NR"),lte:BandChoice(values:[3]),nr:BandChoice(values:[78]))
                await store.apply(BandRequest(router:id,draft:draft,both:false,epoch:epoch))
            }
        }
        await confirm()
        if epochs.contains(name) {
            // Session expiry now recovers by re-login instead of
            // disconnecting: the staged confirmation is invalid and
            // writes stay blocked until re-proof, but the connection
            // and known capabilities survive. The immediate recovery
            // poll may already have re-proven and republished by the
            // time this runs, so accept either the cleared read-only
            // state or the fully recovered one; the epoch must have
            // moved either way so the staged confirmation is dead.
            let blocked = !store.canApply && !store.canRestart &&
                store.lastUpdate == nil && store.fields.isEmpty
            let recovered = store.lastUpdate != nil && !store.fields.isEmpty
            if store.epoch == epoch || store.connected == nil || !(blocked || recovered) ||
                (command == .reboot && rebootKnown && !store.capabilities.reboot) { failures.append(name+"-session") }
            await confirm()
            let epochPosts = await wire.backend.posts.count
            if epochPosts != 0 { failures.append(name+"-reuse") }
        }
        let posts = await wire.backend.posts, paths = await wire.paths
        if paths.contains("/js/config/old/config.js") ||
            (name.hasPrefix("device-") && !paths.contains("/js/config/new/config.js")) { failures.append(name+"-path") }
        // No epoch case may continue to entry bundles after the
        // session loss. keys* lose it at the command token read,
        // after a legitimate discovery scan of the incomplete
        // native fixture already read main.js, so only paths read
        // after discovery count here; auto*/logout* lose it during
        // discovery and must never reach main.js at all.
        if epochs.contains(name) &&
            (paths.dropFirst(pathsBeforeConfirm).contains("/js/main.js") ||
             (name != "keys403" && name != "keysNo" && paths.contains("/js/main.js"))) {
            failures.append(name+"-continued")
        }
        if posts.count != expected { failures.append(name+"=\(posts.count)") }
        if name == "keysNo" {
            let replacement = try RouterAPI(address:"192.168.0.1")
            let fresh = ReviewWire("fresh",native,"")
            await replacement.simulate { try await fresh.respond($0) }
            try await replacement.login(password:"fixture")
            let newInfo = try await replacement.info(), newStatus = try await replacement.status()
            store.useSimulation(replacement,info:newInfo,snapshot:newStatus)
            precondition(!store.canRestart)
            await store.discoverAdvanced()
            precondition(store.canRestart)
            await confirm()
            let count = await fresh.backend.posts.count
            precondition(count == 0)
        }
        if name == "dns-real" { precondition(posts.compactMap { $0["goformId"] } == ["ROUTER_DNS_SETTING"]) }
        await store.disconnect()
    }
    let transitions = ["dual","reversed","cross","hidden","stable","wrong-mode","reverse-cross","unknown-source"]
    for name in transitions {
        let api = try RouterAPI(address:"192.168.0.1"), wire = ReviewWire(name,native,""), store = RouterStore()
        await api.simulate { req in
            let r = try await wire.respond(req)
            guard req.url!.absoluteString.contains("lte_pci,") || req.url!.absoluteString.contains("lte_pci%2C") else { return r }
            let written = await wire.backend.posts.count > 0
            var f = ["network_type":"ENDC","net_select":"LTE_AND_5G","lte_band_lock":"0x5",
                     "nr5g_nsa_band_lock":written ? "78" : "77","nr5g_sa_band_lock":"41"]
            if name == "dual" { f["current_network_mode"] = "Only_LTE" }
            if name == "reversed" { f["net_select"] = "Only_LTE"; f["current_network_mode"] = "LTE_AND_5G" }
            if (["cross","hidden"].contains(name) && written) || (name == "reverse-cross" && !written) {
                f["network_type"] = "SA"; f["net_select"] = "Only_5G"
                if name == "cross" { f["nr5g_nsa_band_lock"] = "77"; f["nr5g_sa_band_lock"] = "78" }
            }
            if name == "unknown-source" && written { f["nr5g_nsa_band_lock"] = nil; f["nr5g_band_mask"] = "78" }
            if name == "wrong-mode" {
                f["network_type"] = "LTE"; f["net_select"] = "Only_LTE"
                f["nr5g_nsa_band_lock"] = "77"; f["nr5g_sa_band_lock"] = "77"; f["nr5g_band_mask"] = "78"
            }
            return (try JSONEncoder().encode(f),r.1)
        }
        try await api.login(password:"fixture")
        let details = try await api.info(), status = try await api.status()
        precondition(status["nr5g_sa_band_lock"] != nil)
        store.useSimulation(api,info:details,snapshot:status)
        let id = store.connected!.id, both = name == "dual" || name == "reversed"
        let d = BandDraft(isNR:true,lte:BandChoice(values:[3]),nr:BandChoice(values:[78]))
        await store.apply(BandRequest(router:id,draft:d,both:both,epoch:store.epoch))
        let first = await wire.backend.posts.count
        if name == "wrong-mode" {
            if first != 0 { failures.append(name+"=\(first)") }
        } else if both {
            // Configured-mode fields disagreeing must not block applying both
            // masks; the dual display state stays honestly unknown.
            if first != 2 || store.previous?.nr != [77] ||
                RadioSnapshot(fields:status).dual != .unknown { failures.append(name+"-dual") }
        } else if name == "stable" {
            precondition(first == 1 && store.previous?.nr == [77] && store.bandResult.contains("تم التطبيق"))
            let previous = store.previous!
            let saved = BandChoice(values:previous.nr!,restoreSource:previous.nrSource)
            let pending = BandRequest(router:id,draft:BandDraft(isNR:true,nr:saved),both:false,epoch:store.epoch)
            let same = store.fields
            for blocked in ["Only_LTE","Only_WCDMA"] {
                store.stopPolling()
                store.fields["net_select"] = blocked
                await store.apply(pending)
                let count = await wire.backend.posts.count
                precondition(count == 1 && store.previous?.nr == nil)
                precondition(store.auditNR?.result(store.fields,nr:true).configuration == .unknown)
            }
            store.stopPolling()
            store.fields["network_type"] = "SA"
            store.fields["net_select"] = "Only_5G"
            await store.apply(pending)
            let afterSwitch = await wire.backend.posts.count
            precondition(afterSwitch == 1 && store.previous?.nr == nil)
            store.stopPolling()
            store.fields = same
            await store.apply(pending)
            let masks = await wire.backend.posts.compactMap { $0["nr5g_band_mask"] }
            precondition(masks == ["78","77"])
        } else if first != 1 || store.previous?.nr != nil || store.bandResult.contains("تم التطبيق") ||
                    store.auditNR?.result(store.fields,nr:true).configuration != .unknown { failures.append(name+"-context") }
        await store.disconnect()
    }
    precondition(failures.isEmpty,"Build 15 review: \(failures)")
    print("Build 15 review passed: \(cases.count) command/session cases and \(transitions.count) mode/restore cases")
}

// Repeat the independent review at the same confirmation boundary as the app.
@MainActor func verifyWriteEvidence() async throws {
    let dns = AdvancedCommand.dns(DNSChoice(primary:"1.1.1.1",secondary:"",automatic:false)!)
    let native = B11.prefix + B11.service
    let mode = "var mode={goformId:'SET_BEARER_PREFERENCE'};"
    let bridge = "function f(e){return {isTest:ci,goformId:'OPERATION_MODE',opMode:e.opMode,ethernet_port_specified:e.ethernet_port_specified}}"
    let apn = "function oi(){function e(e,t){var n={isTest:ci,goformId:'ROUTER_DNS_SETTING',dns_mode:e.dns_mode,ipv6_dns_mode:e.dns_mode};return 'manual'==e.dns_mode&&(n.prefer_dns_manual=e.prefer_dns_manual,n.standby_dns_manual=e.standby_dns_manual,n.ipv6_prefer_dns_manual=e.ipv6_prefer_dns_manual,n.ipv6_standby_dns_manual=e.ipv6_standby_dns_manual),n}function t(e){return e&&'success'==e.result?e:ui}return s(arguments,{},e,t,null,!0)}"
    // Simulate the store re-reading identity after transient telemetry failures
    // cleared details, while the transport still holds its first verified pin.
    let rebound = try RouterAPI(address:"192.168.0.1"), store = RouterStore(), wire = AdvancedFixture()
    await rebound.simulate { try await wire.respond($0) }
    try await rebound.login(password:"fixture")
    _ = try await rebound.info()
    store.useSimulation(rebound,info:[:],snapshot:[:])
    let original = store.epoch
    await rebound.simulate { req in
        let response = try await wire.respond(req)
        let cmd = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "cmd" }?.value ?? ""
        guard cmd.hasPrefix("hardware_version,") else { return response }
        var changed = B11.info
        changed["wa_inner_version"] = "BD_UKH3GMC801AV1.0.0B16"
        return (try JSONEncoder().encode(changed),response.1)
    }
    await store.refresh()
    let stillAuthenticated = await rebound.hasSession()
    precondition(!stillAuthenticated && !store.canApply && store.connected == nil && store.epoch != original)
    precondition(store.lastUpdate == nil && store.fields.isEmpty && store.details.isEmpty)
    precondition(!store.diagnosticReport.summary.contains(DiagnosticState.fresh.rawValue))
    await store.disconnect()

    let cases:[(String,String,String,AdvancedCommand?,Int)] = [
        ("nested","function f(){return {data:{goformId:'REBOOT_DEVICE'}}}","",.reboot,0),
        ("list","var a=[0,{goformId:'REBOOT_DEVICE'}];","",.reboot,0),
        ("comma","function f(){return {goformId:'REBOOT_DEVICE'},{goformId:'OTHER'}}","",.reboot,0),
        ("reassign","var x={goformId:'REBOOT_DEVICE'},x={goformId:'OTHER'};","",.reboot,0),
        ("dnsNested","function f(){return {data:{goformId:'APN_PROC_EX'}}}","",dns,0),
        ("dnsComma","function f(){return {goformId:'APN_PROC_EX'},x}","",dns,0),
        ("LTEbad","function f(e){return {goformId:'BAND_SELECT',is_gw_band:1,gw_band_mask:1,is_lte_band:0,lte_band_mask:null}}","",nil,0),
        ("NRbad","function f(e){return {goformId:'WAN_PERFORM_NR5G_BAND_LOCK',nr5g_band_mask:undefined}}","",nil,0),
        ("NRdiscard","function f(e){return {goformId:'WAN_PERFORM_NR5G_BAND_LOCK',nr5g_band_mask:e.nr5g_band_mask},x}","",nil,0),
        ("NRliteral","function f(e){return {goformId:'WAN_PERFORM_NR5G_BAND_LOCK',nr5g_band_mask:e.nr5g_band_mask}}","",nil,1),
        ("mut",mode,"var cfg={DEVICE:'old'};cfg.DEVICE='new';",.mode(.lte),0),
        ("brackets",mode,"var cfg={DEVICE:'old'};cfg['DEVICE']='new';",.mode(.lte),0),
        ("short",mode,"var DEVICE='new',cfg={DEVICE:'old',DEVICE};",.mode(.lte),0),
        ("array",mode,"var cfg={AUTO_MODES:[{value:'Only_LTE'}]};cfg.AUTO_MODES[0].value='Only_5G';",.mode(.lte),0),
        ("bridge",bridge,"var cfg={bridge:'LTE_BRIDGE'};cfg.bridge=false;",.bridge(true),0),
        ("shadow",bridge,"var bridge=false;var cfg={bridge:'LTE_BRIDGE',bridge};",.bridge(true),0),
        ("restartModel",native,"",.reboot,0),("restartVersion",native,"",.reboot,0),
        ("first",apn,"",dns,0),("second",apn,"",dns,1),("stableDNS",apn,"",dns,1),
        ("NRlate",native,"",nil,1),("NRstale",native,"",nil,0),
        ("NRmask",native,"",nil,0),("LTEmask",native,"",nil,0),("secondLateWithinWindow",apn,"",dns,1),
        ("expired",native,"",nil,0),("denied",native,"",nil,0)
    ]
    for (name,service,config,command,expected) in cases {
        let wire = ReviewWire(name,service,config), api = try RouterAPI(address:"192.168.0.1"), store = RouterStore()
        let expired = name == "expired" || name == "denied"
        await api.simulate { req in
            let url = req.url!
            let cmd = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "cmd" }?.value ?? ""
            func reply(_ fields:[String:String],_ code:Int = 200) throws -> (Data,URLResponse) {
                (try JSONEncoder().encode(fields),HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:nil)!)
            }
            if cmd.hasPrefix("hardware_version,") { return try expired ? reply(["loginfo":" NO "],name == "denied" ? 403 : 200) : reply(B11.info) }
            if name == "NRlate" && url.path == "/js/service.js" { try await Task.sleep(for:.milliseconds(1600)) }
            if cmd.hasPrefix("wa_inner_version,") {
                let written = await wire.backend.posts.count
                _ = try await wire.respond(req)
                var keys = ["wa_inner_version":B11.info["wa_inner_version"]!,"cr_version":"B"]
                if name == "first" || name == "restartModel" || (name == "second" && written == 1) {
                    keys["wa_inner_version"] = "BD_UKH3GMC888V1.0.0B15"
                }
                if name == "restartVersion" { keys["wa_inner_version"] = "BD_UKH3GMC801AV1.0.0B16" }
                if name == "secondLateWithinWindow" && written == 1 { try await Task.sleep(for:.milliseconds(1600)) }
                if name == "NRmask" { keys["nr5g_nsa_band_lock"] = "41" }
                if name == "LTEmask" { keys["lte_band_lock"] = "0x5" }
                if name == "NRstale" { keys["net_select"] = "Only_LTE"; keys["network_type"] = "ENDC" }
                return try reply(keys)
            }
            return try await wire.respond(req)
        }
        try await api.login(password:"fixture")
        if expired {
            store.useSimulation(api,info:[:],snapshot:[:]); store.lastUpdate = nil
            let epoch = store.epoch
            await store.refresh()
            precondition(store.connected == nil && store.epoch != epoch && store.fields.isEmpty && store.lastUpdate == nil)
            precondition(!store.diagnosticReport.summary.contains(DiagnosticState.fresh.rawValue))
        } else {
            let info = try await api.info(), status = try await api.status()
            store.useSimulation(api,info:info,snapshot:status)
            let id = store.connected!.id, epoch = store.epoch
            if let command {
                await store.discoverAdvanced()
                if name == "secondLateWithinWindow" { store.lastUpdate = Date().addingTimeInterval(-8.0) }
                await store.applyAdvanced(command,router:id,confirmedEpoch:epoch)
            } else {
                if name == "NRlate" { store.lastUpdate = Date().addingTimeInterval(-8.0) }
                let draft = BandDraft(isNR:name.hasPrefix("NR"),lte:BandChoice(values:[3]),nr:BandChoice(values:[78]))
                await store.apply(BandRequest(router:id,draft:draft,both:false,epoch:epoch))
            }
            if name == "NRlate" { precondition(store.bandResult.contains("قبل الراوتر الطلب")) }
            if ["first","restartModel","restartVersion"].contains(name) {
                precondition(store.connected == nil && store.epoch != epoch,name)
            }
        }
        let posts = await wire.backend.posts, paths = await wire.paths
        precondition(!paths.contains("/js/config/old/config.js") && posts.count == expected,name)
        if name == "second" { precondition(posts.first?["goformId"] == "ROUTER_DNS_SETTING") }
        // The 1.6s token delay after an 8s-old reading stays inside
        // the 30s authorization window, so the single DNS post lands.
        if name == "secondLateWithinWindow" { precondition(posts.compactMap { $0["goformId"] } == ["ROUTER_DNS_SETTING"]) }
        await store.disconnect()
    }
}

private actor NRReviewReads {
    var count = 0
    func next() -> Int { count += 1; return count }
}

@MainActor func verifyNRConfirmation() async throws {
    // Pre-fill values at the actual form boundary, then refresh during review.
    for test in ["stable","manual","missingOrigin","changed","absent","channel","pci","band","cellID",
                 "conflictingID","late","keys","route","stale","wrongTarget","unlock","refreshing"] {
        let wire = AdvancedFixture(), store = RouterStore(), reads = NRReviewReads()
        let api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { req in
            let reply = try await wire.respond(req)
            let cmd = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "cmd" }?.value ?? ""
            if cmd.hasPrefix("wa_inner_version,"), test == "keys" {
                var keys = try JSONDecoder().decode([String:String].self,from:reply.0)
                keys["nr5g_action_channel"] = "642000"
                return (try JSONEncoder().encode(keys),reply.1)
            }
            guard cmd.hasPrefix("lte_pci,") else { return reply }
            let number = await reads.next()
            var fields = ["network_type":"ENDC","net_select":"LTE_AND_5G","nr5g_action_band":"n78",
                          "nr5g_pci":"0x26","nr5g_action_channel":"640000","Z5g_rsrp":"-98","nr5g_cell_id":"1af"]
            if number > 1 {
                switch test {
                case "manual","changed","refreshing":
                    if test == "refreshing" { try await Task.sleep(for:.milliseconds(100)) }
                    fields["nr5g_pci"] = "0x28"; fields["nr5g_action_channel"] = "642000"
                case "absent": fields["network_type"] = "LTE"
                case "pci": fields["nr5g_pci"] = "0x28"
                case "channel": fields["nr5g_action_channel"] = "642000"
                case "band": fields["nr5g_action_band"] = "n77"
                case "cellID": fields["nr5g_cell_id"] = "1b0"
                case "conflictingID": fields["Z5g_CELL_ID"] = "1b0"
                case "late" where number >= 3: fields["nr5g_action_channel"] = "642000"
                default: fields["Z5g_rsrp"] = "-95"
                }
            }
            return (try JSONEncoder().encode(fields),reply.1)
        }
        try await api.login(password:"fixture")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        await store.discoverAdvanced()
        let owner = store.connected!.id, epoch = store.epoch
        var draft = NRLockDraft()
        draft.scs = "60"
        draft.fill(from:fields)
        precondition(draft.scs.isEmpty && draft.pci == "38" && draft.channel == "640000" && draft.band == "78")
        draft.scs = "30"
        precondition(draft.observed != nil && draft.matches(fields))
        if test == "manual" {
            draft = NRLockDraft()
            draft.pci = "38"; draft.channel = "642000"; draft.band = "78"; draft.scs = "60"
            draft.channel = "640000"
            precondition(draft.scs.isEmpty && draft.source == .manual)
            draft.scs = "30"
        }
        var command = draft.command!
        if test == "wrongTarget" { command = .nrCell(38,642000,78,30,false) }
        if test == "unlock" { command = .nrCell(0,0,0,0,true) }
        let origin:NRLockSource? = ["missingOrigin","unlock"].contains(test) ? nil : draft.source
        let refresh = Task { @MainActor in await store.refresh() }
        if test == "refreshing" {
            for _ in 0..<100 where !store.refreshing { await Task.yield() }
            precondition(store.refreshing)
        } else { await refresh.value }
        if test == "changed" {
            precondition(!draft.matches(store.fields))
            draft.fill(from:store.fields)
            precondition(draft.scs.isEmpty && draft.channel == "642000")
        }
        if test == "route" { store.pathChanged(available:false) }
        if test == "stale" { store.lastUpdate = Date().addingTimeInterval(-11) }
        await store.applyAdvanced(command,router:owner,confirmedEpoch:epoch,nrSource:origin)
        await refresh.value
        let posts = await wire.posts
        let expected = test == "unlock" ? ["0,0,0,0"] : ["stable","manual"].contains(test) ? ["38,640000,78,30"] : []
        precondition(posts.count == expected.count && posts.compactMap { $0["nr5g_cell_lock"] } == expected,test)
        if ["changed","absent","channel","pci","band","late","keys","refreshing"].contains(test) {
            precondition(store.advancedResult.contains("5G"),test)
        }
        await store.disconnect()
    }
}

func verifyNeighborHistoryQuality() {
    var fields = ["network_type":"LTE","wan_active_band":"B3","wan_active_channel":"1300","lte_pci":"1e","lte_rsrp":"-92"]
    let start = Date()
    func sample(_ raw:String,_ offset:Double) -> NeighborReading {
        fields["ngbr_cell_info"] = raw
        return NeighborReading(fields:fields,at:start.addingTimeInterval(offset))
    }
    let invalid = "500,160,-6,-42,NR"
    var log = NeighborLog()
    log.record(sample(invalid,0))
    let first = log.entry(for:"500-160")!
    precondition(!first.cell.isLockable && first.bestRSRP == nil && first.bestRSRQ == nil)
    precondition(first.cell.hasUnverifiedFormat && first.cell.pciRadixAmbiguous)
    precondition(CellRow.nearby([first.cell])[0].metrics.isEmpty)
    // Ambiguous PCI with a valid format still enters the best signal.
    log.record(sample("500,160,-9,-98,14",1))
    let ambiguousBest = log.entry(for:first.id)!
    precondition(!ambiguousBest.cell.isLockable && ambiguousBest.cell.pciRadixAmbiguous
                 && !ambiguousBest.cell.hasUnverifiedFormat)
    precondition(ambiguousBest.bestRSRP == -98 && ambiguousBest.bestRSRQ == -9)
    precondition(CellRow.nearby([ambiguousBest.cell])[0].metrics[.rsrp] == -98)
    log.record(sample(invalid,2))
    let blocked = log.entry(for:first.id)!
    precondition(!blocked.cell.isLockable && blocked.bestRSRP == -98 && blocked.bestRSRQ == -9)
    log.record(sample("500,a0,-11,-100,13",3))
    let latest = log.entry(for:first.id)!
    precondition(latest.first == start && latest.last == start.addingTimeInterval(3) && latest.cell.isLockable)
    precondition(latest.bestRSRP == -98 && latest.bestRSRQ == -9)
    log.record(sample("500,160,-7,-101",4))
    precondition(log.entry(for:first.id)?.bestRSRQ == -7 && log.entry(for:first.id)?.bestRSRP == -98)
    for batch in 0..<3 {
        let lower = 10 + batch * 150
        let channels:[String] = (lower..<(lower+150)).map { String($0) + ",320,-10,-98" }
        let raw = channels.joined(separator:";")
        log.record(sample(raw,Double(5+batch)))
    }
    let rows = log.entries
    precondition(rows.count == 256 && Set(rows.map(\.id)).count == 256 && log.entry(for:first.id) == nil)
    precondition(rows.allSatisfy { log.entry(for:$0.id)?.last == $0.last })
    precondition(zip(rows,rows.dropFirst()).allSatisfy { $0.last > $1.last || ($0.last == $1.last && $0.id < $1.id) })
}

@MainActor func verifyAdministrationRecovery() async throws {
    for test in ["activationTimeout","activationReplaced","adminExpired","adminRace"] {
        let store = RouterStore(), api = try RouterAPI(address:"192.168.0.1")
        let wire = AdvancedFixture(failActivate:true)
        let home = WiFiRoute(index:4,address:0xc0a80002,mask:0xffffff00,gateways:[])
        store.observeWiFi(.usable(home))
        await api.simulate { req in
            let q = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems ?? []
            let cmd = q.first { $0.name == "cmd" }?.value ?? ""
            let reply = try await wire.respond(req)
            if cmd.hasPrefix("apn_mode,") && test == "adminExpired" {
                return (Data(#"{"loginfo":" no "}"#.utf8),reply.1)
            }
            if cmd.hasPrefix("apn_mode,") && test == "adminRace" {
                await store.observeWiFi(.unavailable)
                return (Data(#"{"wan_apn":"should-not-publish"}"#.utf8),reply.1)
            }
            if await wire.posts.count == 1 {
                if cmd.hasPrefix("hardware_version,") && test == "activationReplaced" {
                    return (Data(#"{"model_name":"MC888"}"#.utf8),reply.1)
                }
                if cmd.hasPrefix("lte_pci,") {
                    return (Data(#"{"network_type":"LTE","wan_active_band":"B7","lte_rsrp":"-112"}"#.utf8),reply.1)
                }
            }
            return reply
        }
        try await api.login(password:"fixture")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        await store.discoverAdvanced()
        let id = store.connected!.id, original = store.epoch
        let isDNS = test.hasPrefix("activation")
        if isDNS {
            let dns = DNSChoice(primary:"1.1.1.1",secondary:"",automatic:false)!
            await store.applyAdvanced(.dns(dns),router:id,confirmedEpoch:original)
            for _ in 0..<3000 {
                if !store.refreshing && (store.lastUpdate != nil || store.connected == nil) { break }
                try await Task.sleep(for:.milliseconds(5))
            }
        } else {
            // The discovery poll must not republish over the expired
            // administration read before the state below is checked.
            store.stopPolling()
            await store.readAdministration()
        }
        let posts = await wire.posts.count
        let unknown = test == "activationTimeout"
        // The post-activation readback lost loginfo, which interrupts
        // trust and bumps the epoch; the following identity-verified
        // recovery poll (no explicit denial) restores readiness, but
        // the original confirmation below must still not write.
        // adminExpired recovers by re-login (connected, read-only until
        // re-proof); replaced identity and Wi-Fi loss still disconnect.
        let passed = posts == (isDNS ? 1 : 0) && store.canApply == unknown && store.epoch != original &&
            store.administration == nil && (unknown ? store.connected != nil && store.lastUpdate != nil :
                test == "adminExpired" ? store.connected != nil && store.fields.isEmpty :
                store.connected == nil && store.fields.isEmpty)
        print("ADMIN",test,"POST",posts,"ready",store.canApply,"sameEpoch",store.epoch == original,"band",store.fields["wan_active_band"] ?? "-","pass",passed)
        precondition(passed,test)
        if unknown { precondition(!store.advancedResult.isEmpty) }
        await store.applyAdvanced(.reboot,router:id,confirmedEpoch:original)
        let after = await wire.posts.count
        precondition(after == posts)
        await store.disconnect()
    }
}

// A dispatched non-idempotent command (reboot) must
// never be resent after the session drops: exactly one POST, no
// re-login, and a sent-but-unconfirmed error.
private actor DispatchWire {
    let backend = AdvancedFixture()
    let denyOnPost:Int
    var posts = [String]()
    var logins = 0
    init(denyOnPost:Int) { self.denyOnPost = denyOnPost }
    func respond(_ req:URLRequest) async throws -> (Data,URLResponse) {
        if req.httpMethod == "POST" {
            var c = URLComponents()
            c.percentEncodedQuery = String(decoding:req.httpBody ?? Data(),as:UTF8.self)
            let body = Dictionary(uniqueKeysWithValues:(c.queryItems ?? []).map{($0.name,$0.value ?? "")})
            if body["goformId"] == "LOGIN" { logins += 1; return try await backend.respond(req) }
            posts.append(body["goformId"] ?? "?")
            if posts.count == denyOnPost {
                return (Data(#"{"loginfo":"no"}"#.utf8),
                        HTTPURLResponse(url:req.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
            }
            return (Data(#"{"result":"success"}"#.utf8),
                    HTTPURLResponse(url:req.url!,statusCode:200,httpVersion:nil,headerFields:nil)!)
        }
        return try await backend.respond(req)
    }
}

@MainActor func verifyNonIdempotentDispatch() async throws {
    let dns = DNSChoice(primary:"1.1.1.1",secondary:"",automatic:false)!
    for (name,denyOnPost,expected) in [("reboot",1,["REBOOT_DEVICE"])] {
        let wire = DispatchWire(denyOnPost:denyOnPost)
        let api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await wire.respond($0) }
        try await api.login(password:"fixture")
        _ = try await api.info()
        _ = try await api.discoverCapabilities()
        let confirmed = try await api.status()
        await api.authorize(reading:Date(),context:confirmed) { true }
        do {
            if name == "reboot" { try await api.reboot() }
            else { try await api.setDNS(dns) { true } }
            preconditionFailure("dispatched \(name) reported success")
        } catch let failure as RestartDispatchFailure {
            precondition(name == "reboot" && failure.dispatched)
            guard case RouterError.dispatchedUnconfirmed = failure.cause else {
                preconditionFailure("reboot cause was \(failure.cause)")
            }
        } catch RouterError.dispatchedUnconfirmed {
            precondition(name == "apnSave")
        } catch RouterError.rejected(let reason) {
            precondition(name == "apnActivate" && reason.contains("ولم يتأكد تفعيله"))
        }
        let posts = await wire.posts, logins = await wire.logins
        precondition(posts == expected && logins == 1,"\(name) posts=\(posts) logins=\(logins)")
        await api.disconnect()
    }
    print("Non-idempotent dispatch: reboot sent once, never resent after session drop")
}

// A transiently missing identity field is incomplete, not a different
// device: the session survives and a later complete reply re-proves it.
private actor IdentityWire {
    let backend = AdvancedFixture()
    var omit:String?
    func setOmit(_ key:String?) { omit = key }
    func respond(_ req:URLRequest) async throws -> (Data,URLResponse) {
        let cmd = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems?
            .first(where:{ $0.name == "cmd" })?.value ?? ""
        let reply = try await backend.respond(req)
        guard cmd.hasPrefix("hardware_version,"), let omit else { return reply }
        var fields = B11.info
        fields.removeValue(forKey:omit)
        return (try JSONEncoder().encode(fields),reply.1)
    }
}

@MainActor func verifyPartialIdentity() async throws {
    let wire = IdentityWire()
    let api = try RouterAPI(address:"192.168.0.1")
    await api.simulate { try await wire.respond($0) }
    try await api.login(password:"fixture")
    _ = try await api.info()
    await wire.setOmit("web_version")
    let partial = try await api.info()
    precondition(partial["model_name"] == "MC801A" && partial["web_version"] != nil)
    await wire.setOmit("model_name")
    do { _ = try await api.info(); preconditionFailure("missing model accepted") }
    catch RouterError.invalidResponse {}
    let preservedSession = await api.hasSession()
    precondition(preservedSession)
    await wire.setOmit(nil)
    _ = try await api.info()
    let restoredSession = await api.hasSession()
    precondition(restoredSession)
    await api.disconnect()
    print("Partial identity: missing field re-read, session preserved")
}

@MainActor func verifyGamingModels() async throws {
    // Catalog shape: ten games, eight cities, seven Cloudflare PoPs.
    precondition(GamingGame.allCases.count == 10 && GamingCity.allCases.count == 8)
    precondition(GamingCity.allCases.filter { $0.cloudflarePoP != nil }.count == 7)
    precondition(GamingCity.abuDhabi.cloudflarePoP == nil)
    precondition(GamingCity.fromPoP("DXB") == .dubai && GamingCity.fromPoP("auh") == nil)
    precondition(GamingCatalog.sampleCount == 30)

    // Ten games in the owner's order; Apex replaces Dota 2.
    precondition(GamingGame.allCases.map(\.title) == [
        "Valorant", "Counter-Strike 2", "PUBG", "Fortnite", "Apex Legends",
        "Call of Duty", "Overwatch 2", "Rainbow Six Siege",
        "League of Legends", "Rocket League"])
    precondition(GamingGame(rawValue: "dota2") == nil)
    precondition(GamingGame.cs2.steamAppID == 730 && GamingGame.apex.steamAppID == nil)

    // Only documented targets are presented as game infrastructure.
    let fortnite = GamingCatalog.targets(for: .fortnite)
    precondition(fortnite.map(\.host) == ["ping-bah.ds.on.epicgames.com",
                                          "ping-mum.ds.on.epicgames.com",
                                          "ping-il.ds.on.epicgames.com"])
    precondition(fortnite.allSatisfy { $0.kind == .officialICMP && $0.methods == [.icmp] })
    precondition(fortnite[0].city == .manama && fortnite[0].verifiedAt == "2027-01-01")
    let apex = GamingCatalog.targets(for: .apex)
    precondition(apex.count == 1 && apex[0].host == "gamelift-ping.me-south-1.api.aws")
    precondition(apex[0].port == 7770 && apex[0].kind == .udpBeacon)
    precondition(apex[0].methods == [.udpBeacon] && apex[0].beacon == .gameLift)
    let siege = GamingCatalog.targets(for: .siege)
    precondition(siege.count == 1 && siege[0].host == "mpsqosprod.uaenorth.cloudapp.azure.com")
    precondition(siege[0].port == 3075 && siege[0].kind == .udpBeacon)
    precondition(siege[0].methods == [.udpBeacon] && siege[0].beacon == .playFab)
    precondition(GamingGame.siege.evidenceNote.contains("PlayFab"))
    // CS2 relays are live-only and never mixed with a region
    // estimate; the six games without a trustworthy destination
    // expose only the labelled region estimate.
    precondition(GamingCatalog.targets(for: .cs2).isEmpty)
    for game in [GamingGame.valorant, .pubg, .callOfDuty,
                 .overwatch2, .leagueOfLegends, .rocketLeague] {
        let targets = GamingCatalog.targets(for: game)
        precondition(targets.count == 1 && targets[0].kind == .regionEstimate, game.rawValue)
        precondition(targets[0].kind.label.contains("ليس خادم مباراة"))
    }
    // Raw server-type codes never reach the screen.
    precondition(GamingServerType.label("pingHost").contains("نقطة"))
    precondition(GamingServerType.label("valveRelay").contains("وسيط"))
    precondition(!GamingServerType.label("udpBeacon").contains("udpBeacon"))
    precondition(GamingCatalog.hasDocumentedDestination(.cs2))
    precondition(!GamingCatalog.hasDocumentedDestination(.valorant))

    // Documented database shape (fallback table mirrors the JSON).
    let entries = GamingCatalog.fallbackEntries
    precondition(entries.count == 13)
    precondition(Set(entries.map(\.game)).count == 10)
    precondition(entries.allSatisfy { $0.verifiedAt == "2027-01-01" && !$0.source.isEmpty })
    precondition(entries.filter { $0.measurable }.count == 7)
    precondition(entries.filter { !$0.measurable }.allSatisfy { $0.host == nil && $0.availability == "none" })
    precondition(entries.filter { $0.availability == "live" }.allSatisfy { $0.host == nil && $0.game == "cs2" })

    // Beacon wire formats: exact echo for GameLift, flipped header
    // for PlayFab, nonce must match.
    let lift = BeaconPacket.payload(kind: .gameLift, nonce: 42)
    precondition(lift.count < 300 && BeaconPacket.matches(lift, kind: .gameLift, nonce: 42))
    precondition(!BeaconPacket.matches(lift, kind: .gameLift, nonce: 43))
    let fab = BeaconPacket.payload(kind: .playFab, nonce: 42)
    precondition(fab[0] == 0xFF && fab[1] == 0xFF)
    var fabReply = fab; fabReply[0] = 0; fabReply[1] = 0
    precondition(BeaconPacket.matches(fabReply, kind: .playFab, nonce: 42))
    precondition(!BeaconPacket.matches(fab, kind: .playFab, nonce: 42))
    precondition(GamingCatalog.dnsResolvers.allSatisfy { $0.methods == [.udpDNS] && PublicIPv4.isPublic($0.host) })

    // Public-IPv4 guard: LAN/loopback/link-local/CGNAT/reserved refused.
    for good in ["1.1.1.1", "8.8.8.8", "185.60.112.1", "100.63.0.1", "172.32.0.1"] {
        precondition(PublicIPv4.isPublic(good), good)
    }
    for bad in ["192.168.0.1", "10.0.0.1", "172.16.0.1", "127.0.0.1", "169.254.1.1",
                "100.64.0.1", "0.0.0.0", "224.0.0.1", "255.255.255.255", "192.0.2.1",
                "198.51.100.1", "203.0.113.1", "01.2.3.4", "1.2.3", "1.2.3.4.5",
                "example.com", "", "1.1.1.256"] {
        precondition(!PublicIPv4.isPublic(bad), bad)
    }

    // Valve SDR parsing: Gulf pops only, public only, one per pop.
    let sdr = Data("""
    {"pops":{
      "dxb":{"relays":[{"ipv4":"185.25.182.1","port_range":[27015,27030]},
                       {"ipv4":"185.25.182.2","port_range":[27015,27030]}]},
      "fuj":{"relays":[{"ipv4":"192.168.1.1","port_range":[27015,27030]},
                       {"ipv4":"185.25.183.1"}]},
      "fra":{"relays":[{"ipv4":"185.25.184.1","port_range":[27015,27030]}]}
    }}
    """.utf8)
    let relays = ValveSDRConfig.relays(from: sdr)
    precondition(relays.count == 3)
    precondition(relays.filter { $0.pop == "dxb" }.count == 2)
    precondition(relays.first { $0.pop == "dxb" }?.ipv4 == "185.25.182.1")
    precondition(relays.first { $0.pop == "dxb" }?.portRange == 27015...27030)
    precondition(relays.first { $0.pop == "fuj" }?.ipv4 == "185.25.183.1")
    precondition(relays.allSatisfy { $0.target.kind == .valveRelay && $0.target.methods == [.icmp] })
    // A duplicated relay address must not duplicate identifiers.
    let duplicatedSDR = Data("""
    {"pops":{"dxb":{"relays":[{"ipv4":"185.25.182.1"},{"ipv4":"185.25.182.1"},
                              {"ipv4":"185.25.182.2"}]}}}
    """.utf8)
    let deduped = ValveSDRConfig.relays(from: duplicatedSDR)
    precondition(deduped.count == 2 && Set(deduped.map(\.id)).count == 2)
    // Fetch discipline: fresh inside the TTL, backoff after failure.
    let fetchNow = Date(timeIntervalSince1970: 10_000)
    precondition(ValveFetchPolicy.isFresh(
        lastSuccess: fetchNow.addingTimeInterval(-60), now: fetchNow))
    precondition(!ValveFetchPolicy.isFresh(
        lastSuccess: fetchNow.addingTimeInterval(-600), now: fetchNow))
    precondition(ValveFetchPolicy.isBackingOff(
        lastFailure: fetchNow.addingTimeInterval(-30), now: fetchNow))
    precondition(!ValveFetchPolicy.isBackingOff(
        lastFailure: fetchNow.addingTimeInterval(-120), now: fetchNow))
    precondition(ValveSDRConfig.relays(from: Data("not json".utf8)).isEmpty)
    precondition(ValveSDRConfig.relays(from: Data("{}".utf8)).isEmpty)
    precondition(ValveSDRConfig.url(appID: 730)?.absoluteString.contains("appid=730") == true)

    // DNS probe framing.
    let query = DNSProbePacket.query(id: 0x1234)!
    precondition(query.count == 12 + 15 + 5 && query[0] == 0x12 && query[1] == 0x34)
    // A real answer echoes the question and carries an A record.
    var reply = query; reply[2] = 0x81; reply[3] = 0x80; reply[7] = 1
    reply += [0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 1, 1, 1, 1]
    precondition(DNSProbePacket.matches(reply, id: 0x1234))
    precondition(!DNSProbePacket.matches(query, id: 0x1234))
    precondition(!DNSProbePacket.matches(reply, id: 0x9999))
    precondition(DNSProbePacket.query(id: 1, name: "bad..name") == nil)
    // Id alone is not enough: no answer, truncation, a second
    // question, or a different question name are not replies.
    var noAnswer = query; noAnswer[2] = 0x81; noAnswer[3] = 0x80
    precondition(!DNSProbePacket.matches(noAnswer, id: 0x1234))
    var truncated = reply; truncated[2] = 0x83
    precondition(!DNSProbePacket.matches(truncated, id: 0x1234))
    var twoQuestions = reply; twoQuestions[5] = 2
    precondition(!DNSProbePacket.matches(twoQuestions, id: 0x1234))
    var wrongName = reply; wrongName[13] = UInt8(ascii: "x")
    precondition(!DNSProbePacket.matches(wrongName, id: 0x1234))
    var shortAnswer = reply; shortAnswer.removeLast(2)
    precondition(!DNSProbePacket.matches(shortAnswer, id: 0x1234))

    // Cloudflare helpers and honest source labelling.
    precondition(CloudflareSpeed.colo(fromTrace: "fl=1\ncolo=DXB\nip=203.0.113.9\n") == "DXB")
    precondition(CloudflareSpeed.colo(fromTrace: "fl=1\n") == nil)
    precondition(CloudflareSpeed.mbps(bytes: 1_000_000, seconds: 1) == 8)
    precondition(CloudflareSpeed.mbps(bytes: 0, seconds: 1) == nil)
    precondition(CloudflareSpeed.maximumBytes < 75_000_000)
    precondition(CloudflareSpeed.disclaimer.contains("ليس خدمة Speedtest.net"))
    precondition(CloudflareSpeed.disclaimer.contains("Fast.com"))

    // Full statistics over 30 samples with timeouts as loss.
    var samples: [Double?] = (1...27).map { Double($0 * 10) }
    samples += [nil, nil, nil]
    let summary = ProbeSummary(samples: samples)
    precondition(summary.sent == 30 && summary.received == 27)
    precondition(summary.packetLossPercent == 10)
    precondition(summary.minimum == 10 && summary.maximum == 270)
    precondition(summary.median == 140)
    precondition(summary.average == 140)
    precondition(summary.p95 == 260)
    precondition(summary.jitter == 10)
    let even = ProbeSummary(samples: [10, 20, 30, 40])
    precondition(even.median == 25 && even.p95 == 40)
    let empty = ProbeSummary(samples: [])
    precondition(empty.median == nil && empty.p95 == nil && empty.packetLossPercent == nil)
    let allLost = ProbeSummary(samples: [nil, nil])
    precondition(allLost.packetLossPercent == 100 && allLost.median == nil)
    precondition(summary.timeoutCount == 3 && summary.stabilityPercent != nil)
    let steady = ProbeSummary(samples: [20, 21, 19, 20, nil])
    precondition(steady.stabilityPercent == 80 && steady.timeoutCount == 1)
    precondition(allLost.stabilityPercent == 0)
    precondition(empty.stabilityPercent == nil)
    precondition(ProbeSummary.stabilityDefinition.contains("الاستقرار"))

    // Discovery ranking: loss, then median, then jitter; measured
    // no-reply before unavailable before no-destination.
    func row(_ id: String, _ samples: [Double?], unavailable: Bool = false) -> DiscoveryResult {
        DiscoveryResult(id: id, gameTitle: id, targetTitle: id, kindLabel: "k",
                        methodLabel: "ICMP", samples: samples, note: "",
                        unavailable: unavailable)
    }
    let ranked = GamingRanking.ranked([
        row("none", []), row("unavailable", [], unavailable: true),
        row("lost", [nil, nil]), row("slow", [90, 92]),
        row("fast-lossy", [10, nil]), row("fast", [20, 22])])
    precondition(ranked.map(\.id) == ["fast", "slow", "fast-lossy", "lost", "unavailable", "none"])
    // The best badge needs a finished scan with real replies.
    precondition(GamingRanking.bestID(ranked, completed: false) == nil)
    precondition(GamingRanking.bestID(ranked, completed: true) == "fast")
    precondition(GamingRanking.bestID([row("lost", [nil, nil])],
                                      completed: true) == nil)
    precondition(GamingRanking.bestID([], completed: true) == nil)
    // Chart runs break at timeouts instead of bridging over them.
    let runs = GamingChartSegments.segments([10, 12, nil, 20, nil, nil, 30])
    precondition(runs.map { $0.map(\.index) } == [[0, 1], [3], [6]])
    precondition(GamingChartSegments.timeoutIndices([10, nil, 20, nil]) == [1, 3])
    precondition(GamingChartSegments.segments([nil, nil]).isEmpty)

    // Diagnosis relates signal without claiming causation.
    let weak = GamingDiagnosis.lines(summary: ProbeSummary(samples: [120, nil, 200]),
                                     cells: [])
    precondition(weak.contains { $0.contains("ارتباطي لا سببي") })
    precondition(GamingDiagnosis.snapshotLines(cells: []).count == 1)
    // With no signal metrics the diagnosis must not clear the signal.
    precondition(weak.contains { $0.contains("لا قراءة RSRP/RSRQ/SINR") })
    precondition(!weak.contains { $0.contains("لا تبدو ضعيفة") })
    let calmNoSignal = GamingDiagnosis.lines(
        summary: ProbeSummary(samples: [20, 21, 19]), cells: [])
    precondition(calmNoSignal.contains { $0.contains("لا قراءة RSRP/RSRQ/SINR") })
    precondition(!calmNoSignal.contains { $0.contains("لا تشير إلى مشكلة") })

    // Old gaming.v1 records (no metadata fields) still decode, and new
    // records round-trip their estimate/official labelling.
    let oldJSON = Data("""
    [{"id":"\(UUID().uuidString)","date":0,"target":"1.1.1.1","kind":"ICMP",
      "context":null,"label":"old","samples":[20,null,22]}]
    """.utf8)
    let old = try JSONDecoder().decode([GameRecord].self, from: oldJSON)
    precondition(old.count == 1 && old[0].serverID == nil && old[0].targetKind == nil)
    let estimate = GameRecord(target: GamingCatalog.regionEstimate(for: .valorant),
                              kind: .udpDNS, context: nil, label: "x",
                              samples: [30, 31])
    let decoded = try JSONDecoder().decode(
        GameRecord.self, from: JSONEncoder().encode(estimate))
    precondition(decoded.targetKind == .regionEstimate && decoded.gameTitle == "Valorant")
    precondition(decoded.kind == .udpDNS && decoded.target == "1.1.1.1:53")
    precondition(!estimate.comparable(old[0]))
    // Same address, different meaning: an estimate never ranks
    // against the nearest-Cloudflare measurement.
    let nearest = GameRecord(target: GamingCatalog.cloudflareNearest,
                             kind: .udpDNS, context: nil, label: "y",
                             samples: [30, 31])
    precondition(estimate.target == nearest.target)
    precondition(!estimate.comparable(nearest))
    let speed = SpeedRecord(source: "Cloudflare", colo: "DXB", downloadMbps: 100,
                            uploadMbps: 20, latencyMS: 12, jitterMS: 2, context: nil,
                            idleLatencyMS: 12, idleJitterMS: 2,
                            loadedLatencyMS: 45, loadedJitterMS: 9, loadedSampleCount: 7)
    let speedDecoded = try JSONDecoder().decode(
        SpeedRecord.self, from: JSONEncoder().encode(speed))
    precondition(speedDecoded.idleLatencyMS == 12 && speedDecoded.loadedLatencyMS == 45)
    precondition(speedDecoded.loadedSampleCount == 7)
    // --- Build #48 review fixes ---
    // Valve relay addresses are never stored in a record.
    let relayTarget = relays[0].target(game: .cs2)
    let relayRecord = GameRecord(target: relayTarget, kind: .icmp,
                                 context: nil, label: "cs2", samples: [20, 21])
    precondition(!relayRecord.target.contains(relays[0].ipv4))
    precondition(!(relayRecord.serverID ?? "").contains(relays[0].ipv4))
    precondition(!(relayRecord.serverTitle ?? "").contains(relays[0].ipv4))
    precondition(relayRecord.serverID == "valve-dxb")
    let relayDecoded = try JSONDecoder().decode(
        GameRecord.self, from: JSONEncoder().encode(relayRecord))
    precondition(relayDecoded.target == relayRecord.target)
    // A legacy record that did store the address is scrubbed.
    let legacyRelayJSON = Data("""
    {"id":"\(UUID().uuidString)","date":0,"target":"185.25.182.1","kind":"ICMP",
     "context":null,"label":"old","samples":[20],
     "serverID":"valve-dxb-185.25.182.1",
     "serverTitle":"وسيط Valve — دبي (185.25.182.1)",
     "gameTitle":"Counter-Strike 2","cityTitle":"دبي","targetKind":"valveRelay"}
    """.utf8)
    let legacyRelay = try JSONDecoder().decode(GameRecord.self, from: legacyRelayJSON)
    precondition(legacyRelay.needsScrub)
    precondition(!legacyRelay.scrubbed.target.contains("185.25.182.1"))
    precondition(legacyRelay.scrubbed.serverID == "valve-dxb")
    // Endpoint port follows the method, never a catalog port.
    let estimateTarget = GamingCatalog.regionEstimate(for: .valorant)
    precondition(estimateTarget.endpointDescription(method: .icmp) == "1.1.1.1")
    precondition(estimateTarget.endpointDescription(method: .tcp) == "1.1.1.1:443")
    precondition(estimateTarget.endpointDescription(method: .udpDNS) == "1.1.1.1:53")
    precondition(GameRecord(kind: .udpDNS, context: nil, label: "", samples: [1]).target == "1.1.1.1:53")
    precondition(GameRecord(kind: .icmp, context: nil, label: "", samples: [1]).target == "1.1.1.1")
    // DNS error answers are not replies.
    var servfail = query; servfail[2] = 0x81; servfail[3] = 0x02
    precondition(DNSProbePacket.responseCode(servfail, id: 0x1234) == 2)
    precondition(!DNSProbePacket.matches(servfail, id: 0x1234))
    var refused = query; refused[2] = 0x81; refused[3] = 0x05
    precondition(!DNSProbePacket.matches(refused, id: 0x1234))
    // ICMP destination-unreachable classification, including the
    // intermediate-router form whose embedded original packet ties
    // it to this request (different source, same sequence/target).
    precondition(ICMPEchoPacket.isUnreachable([3, 1, 0, 0]))
    precondition(!ICMPEchoPacket.isUnreachable([0, 0, 0, 0]))
    let echoRequest = ICMPEchoPacket.request(sequence: 7, nonce: 42)
    var embeddedIP: [UInt8] = [0x45, 0, 0, 36, 0, 1, 0, 0, 64, 1, 0, 0,
                               192, 168, 0, 2, 185, 25, 182, 1]
    embeddedIP += Array(echoRequest.prefix(8))
    let intermediary: [UInt8] = [3, 1, 0, 0, 0, 0, 0, 0] + embeddedIP
    precondition(ICMPEchoPacket.isUnreachable(
        intermediary, request: echoRequest, targetOctets: [185, 25, 182, 1]))
    precondition(!ICMPEchoPacket.isUnreachable(
        intermediary, request: ICMPEchoPacket.request(sequence: 8, nonce: 42),
        targetOctets: [185, 25, 182, 1]))
    precondition(!ICMPEchoPacket.isUnreachable(
        intermediary, request: echoRequest, targetOctets: [185, 25, 182, 2]))
    // Strict GameServers validation rejects stored live hosts,
    // wrong port/protocol pairs and duplicate ids.
    let goodDB = GameServerDatabase(schemaVersion: 1, verifiedAt: "2027-01-01",
                                    note: "n", entries: GamingCatalog.fallbackEntries)
    // The fallback table satisfies the same shape as the JSON,
    // notes included, so it validates as a database directly.
    precondition(GamingCatalog.fallbackEntries.allSatisfy { !$0.note.isEmpty })
    let filled = GamingCatalog.fallbackEntries.map { entry in
        GameServerEntry(id: entry.id, game: entry.game, region: entry.region,
                        city: entry.city, host: entry.host, port: entry.port,
                        protocolName: entry.protocolName, source: entry.source,
                        sourceURL: entry.sourceURL, verifiedAt: entry.verifiedAt,
                        serverType: entry.serverType, measurable: entry.measurable,
                        availability: entry.availability, note: "note")
    }
    precondition(GamingCatalog.isValidDatabase(
        GameServerDatabase(schemaVersion: 1, verifiedAt: "2027-01-01",
                           note: "n", entries: filled)))
    precondition(GamingCatalog.isValidDatabase(goodDB))
    // A re-verified database with a newer date is accepted when its
    // entries agree with that date, instead of silently falling
    // back to the stale mirrored table.
    let reverified = filled.map { entry in
        GameServerEntry(id: entry.id, game: entry.game, region: entry.region,
                        city: entry.city, host: entry.host, port: entry.port,
                        protocolName: entry.protocolName, source: entry.source,
                        sourceURL: entry.sourceURL, verifiedAt: "2027-06-15",
                        serverType: entry.serverType, measurable: entry.measurable,
                        availability: entry.availability, note: entry.note)
    }
    precondition(GamingCatalog.isValidDatabase(
        GameServerDatabase(schemaVersion: 1, verifiedAt: "2027-06-15",
                           note: "n", entries: reverified)))
    precondition(!GamingCatalog.isValidDatabase(
        GameServerDatabase(schemaVersion: 1, verifiedAt: "2027-06-15",
                           note: "n", entries: filled)))
    precondition(!GamingCatalog.isValidVerifiedDate("2027-13-01"))
    precondition(!GamingCatalog.isValidVerifiedDate("2027-02-31"))
    precondition(GamingCatalog.isValidVerifiedDate("2028-02-29"))
    // Swapping measurability between games keeps every total green;
    // per-game distribution must reject it.
    var swapped = filled
    if let vIdx = swapped.firstIndex(where: { $0.game == "valorant" }),
       let fIdx = swapped.firstIndex(where: { $0.id == "fortnite-bah" }) {
        let v = swapped[vIdx]; let f = swapped[fIdx]
        swapped[vIdx] = GameServerEntry(
            id: v.id, game: v.game, region: v.region, city: v.city,
            host: "ping.example.com", port: 9999, protocolName: "UDP",
            source: v.source, sourceURL: v.sourceURL,
            verifiedAt: v.verifiedAt, serverType: "udpBeacon",
            measurable: true, availability: "static", note: "note")
        swapped[fIdx] = GameServerEntry(
            id: f.id, game: f.game, region: f.region, city: f.city,
            host: nil, port: nil, protocolName: nil,
            source: f.source, sourceURL: f.sourceURL,
            verifiedAt: f.verifiedAt, serverType: "none",
            measurable: false, availability: "none", note: "note")
    }
    precondition(!GamingCatalog.isValidDatabase(
        GameServerDatabase(schemaVersion: 1, verifiedAt: "2027-01-01",
                           note: "n", entries: swapped)))
    precondition(!GamingCatalog.isValidVerifiedDate("15-06-2027"))
    var storedLive = filled
    let cs2Index = storedLive.firstIndex { $0.id == "cs2-dxb-relay" }!
    let cs2 = storedLive[cs2Index]
    storedLive[cs2Index] = GameServerEntry(
        id: cs2.id, game: cs2.game, region: cs2.region, city: cs2.city,
        host: "185.25.182.1", port: nil, protocolName: "ICMP",
        source: cs2.source, sourceURL: cs2.sourceURL,
        verifiedAt: cs2.verifiedAt, serverType: cs2.serverType,
        measurable: true, availability: "live", note: "note")
    precondition(!GamingCatalog.isValidDatabase(
        GameServerDatabase(schemaVersion: 1, verifiedAt: "2027-01-01",
                           note: "n", entries: storedLive)))
    precondition(GamingCatalog.isHostname("ping-bah.ds.on.epicgames.com"))
    precondition(!GamingCatalog.isHostname("185.25.182.1"))
    precondition(!GamingCatalog.isHostname("192.168.0.1"))
    precondition(!GamingCatalog.isHostname("10.0.0.1"))
    precondition(!GamingCatalog.isHostname("-bad.example.com"))
    // Speed methodology: largest payload only, exact body, caps,
    // loaded tail excluded, data warning not understated.
    precondition(CloudflareSpeed.reportedMbps(
        [(bytes: 100_000, seconds: 0.001), (bytes: 25_000_000, seconds: 1)]) == 200)
    precondition(CloudflareSpeed.reportedMbps([]) == nil)
    precondition(CloudflareSpeed.isValidDownload(bytes: 25_000_000, expected: 25_000_000))
    precondition(!CloudflareSpeed.isValidDownload(bytes: 20_000_000, expected: 25_000_000))
    precondition(!CloudflareSpeed.isValidDownload(bytes: 25_000_001, expected: 25_000_000))
    precondition(CloudflareSpeed.isValidSmallResponse(bytes: 65_536))
    precondition(!CloudflareSpeed.isValidSmallResponse(bytes: 65_537))
    precondition(CloudflareSpeed.maximumBytes > 47_200_000)
    precondition(CloudflareSpeed.maximumBytes / 1_000_000 == 48)
    let loadedKept = CloudflareSpeed.loadedSamples(
        [(started: 10, finished: 20, value: 40),
         (started: 90, finished: 110, value: 12),
         (started: 30, finished: 100, value: nil)],
        downloadFinished: 100)
    precondition(loadedKept.count == 2 && loadedKept[0] == 40 && loadedKept[1] == nil)
    // Discovery budget plan.
    let planStart = Date(timeIntervalSince1970: 1_000)
    precondition(!GamingDiscoveryPlan.isExpired(
        startedAt: planStart, now: planStart.addingTimeInterval(10)))
    precondition(GamingDiscoveryPlan.isExpired(
        startedAt: planStart,
        now: planStart.addingTimeInterval(GamingDiscoveryPlan.budgetSeconds + 1)))
    precondition(GamingDiscoveryPlan.remainingSeconds(
        startedAt: planStart, now: planStart) == GamingDiscoveryPlan.budgetSeconds)
    // Discovery order is a seeded permutation, varying per scan.
    let orderA = GamingDiscoveryPlan.shuffledIndices(count: 9, seed: 1)
    let orderB = GamingDiscoveryPlan.shuffledIndices(count: 9, seed: 2)
    precondition(Set(orderA) == Set(0..<9) && Set(orderB) == Set(0..<9))
    precondition(orderA == GamingDiscoveryPlan.shuffledIndices(count: 9, seed: 1))
    precondition(orderA != Array(0..<9) || orderB != Array(0..<9))
    precondition(GamingDiscoveryPlan.shuffledIndices(count: 1, seed: 3) == [0])
    precondition(GamingDiscoveryPlan.shuffledIndices(count: 0, seed: 3).isEmpty)
    // Loaded difference wording stays true for a negative delta.
    let negativeLoaded = CloudflareSpeed.loadedDifferenceLine(
        idle: 40, loaded: 35, sampleCount: 7)
    precondition(negativeLoaded.contains("لم يرتفع"))
    precondition(!negativeLoaded.contains("أعلى"))
    precondition(CloudflareSpeed.loadedDifferenceLine(
        idle: 20, loaded: 65, sampleCount: 7).contains("أعلى"))
    precondition(CloudflareSpeed.loadedDifferenceLine(
        idle: 20, loaded: 20, sampleCount: 7).contains("مساوٍ"))
    // Secondary CA churn is not a material context change; a new
    // primary carrier or mode is.
    let caContext = GameContext(
        mode: "auto · LTE+", carriers: ["P/B3/1300/30", "S/B1/500/20"],
        evidenceVersion: 1)
    let noCAContext = GameContext(
        mode: "auto · LTE", carriers: ["P/B3/1300/30"], evidenceVersion: 1)
    precondition(caContext.materiallyMatches(noCAContext))
    precondition(caContext != noCAContext)
    precondition(!caContext.materiallyMatches(GameContext(
        mode: "auto · LTE", carriers: ["P/B20/6200/30"], evidenceVersion: 1)))
    precondition(!caContext.materiallyMatches(GameContext(
        mode: "auto · ENDC", carriers: ["P/B3/1300/30"], evidenceVersion: 1)))
    // Stability ignores invalid samples the same way summaries do.
    let invalidStability = ProbeSummary(samples: [20, -5, 20, 999_999])
    precondition(invalidStability.sent == 4 && invalidStability.received == 2)
    precondition(invalidStability.stabilityPercent == 50)
    precondition(ProbeSummary.stabilityDefinition.contains("30 عينة"))
    precondition(ProbeSummary.stabilityDefinition.contains("10 عينات لكل وجهة"))
    // Honest source naming: no official-Epic claim, beacon link
    // to a specific game is stated as unproven.
    precondition(!GamingGame.fortnite.evidenceNote.contains("رسمية من Epic"))
    precondition(GamingGame.fortnite.evidenceNote.contains("مصدر ثالث"))
    precondition(GamingGame.apex.evidenceNote.contains("لا يثبت"))
    precondition(GamingGame.siege.evidenceNote.contains("لا يثبت"))
    // NetworkProbe guards refuse private destinations without
    // touching the network (TCP included).
    // Hoisted awaits: precondition's autoclosure cannot be async.
    let privateTCP = await NetworkProbe.sampleTCP(host: "192.168.0.1", port: 443, token: nil)
    precondition(privateTCP == .unavailable)
    let privateDNS = await NetworkProbe.sampleDNS(host: "192.168.0.1", token: nil)
    precondition(privateDNS == .unavailable)
    let privateResolve = await NetworkProbe.resolveTimed("192.168.0.1")
    precondition(privateResolve == nil)
    let cancelledToken = ProbeCancellation()
    cancelledToken.cancel()
    let cancelledResolve = await NetworkProbe.resolveTimed("example.com", token: cancelledToken)
    precondition(cancelledResolve == nil)
    // GamingStore guard paths without a router: nothing starts,
    // nothing is claimed saved, relay fetch is gated on readiness.
    let gamingStore = GamingStore()
    precondition(!gamingStore.busy && gamingStore.discoveryBestID == nil)
    gamingStore.fetchRelays(for: .cs2)
    precondition(!gamingStore.busy && !gamingStore.relayMessage.isEmpty)
    gamingStore.runSpeedtest()
    precondition(!gamingStore.busy && !gamingStore.message.isEmpty)
    gamingStore.runDiscovery()
    precondition(!gamingStore.busy)
    gamingStore.stop()
    precondition(!gamingStore.busy)
    print("Gaming model checks passed")
}
