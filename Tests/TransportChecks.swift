import Foundation

private actor Fixture {
    let fail: Int
    var posts = [String]()
    var statusReads = 0
    var tokens = 0
    init(_ fail: Int) { self.fail = fail }
    func respond(_ req: URLRequest) throws -> (Data,URLResponse) {
        let url = req.url!
        precondition(url.host == "192.168.0.1" && url.scheme == "http" && !req.httpShouldHandleCookies)
        precondition(req.value(forHTTPHeaderField:"Referer") == "http://192.168.0.1/")
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)!.queryItems ?? []
        let cmd = query.first { $0.name == "cmd" }?.value ?? ""
        var headers = [String:String]()
        var reply = [String:String]()
        if url.path.contains("/js/") {
            let text = url.path.hasSuffix("service.js") ? B11.service.replacingOccurrences(of:"REBOOT_DEVICE",with:"OTHER") : ""
            return (Data(text.utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!)
        }
        if cmd == "LD" {
            precondition(req.httpMethod == "GET" && query.contains(where:{$0.name == "_"})
                         && !query.contains(where:{$0.name == "multi_data"}))
            reply = ["LD":"TEST-CHALLENGE"]
        } else if req.httpMethod == "POST" && String(decoding:req.httpBody ?? Data(),as:UTF8.self).contains("goformId=LOGIN") {
            let body = String(decoding:req.httpBody ?? Data(),as:UTF8.self)
            precondition(url.path.hasSuffix("/goform_set_cmd_process")
                         && body.contains("password=6E91DF3725841D03A287BD5320231D0E744A1DBCC72E3AD2F9A74AB155223F7E")
                         && !url.absoluteString.contains("password="))
            reply = ["result":"4"]
            if fail != 6 { headers["Set-Cookie"] = "stok=sample; Path=/; HttpOnly" }
        } else {
            precondition(req.value(forHTTPHeaderField:"Cookie") == "stok=sample")
            if cmd.hasPrefix("hardware_version,") {
                reply = ["hardware_version":fail == 3 ? "OTHER" : "MC801AHW-1.0.0"]
            } else if cmd == "RD" {
                // RD is read separately, without multi_data, cache-busted.
                precondition(req.httpMethod == "GET" && query.contains(where:{$0.name == "_"})
                             && !query.contains(where:{$0.name == "multi_data"}))
                reply = ["RD":"C"]
            } else if cmd.hasPrefix("wa_inner_version,") {
                tokens += 1
                precondition(!cmd.contains("RD"))
                if fail == 20 { return (Data("{}".utf8),HTTPURLResponse(url:url,statusCode:403,httpVersion:nil,headerFields:nil)!) }
                if fail == 21 { return (Data(#"{"wa_inner_version":" ","cr_version":"B"}"#.utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!) }
                if fail == 17 { throw CancellationError() }
                if fail == 18 { throw URLError(.networkConnectionLost) }
                reply = ["wa_inner_version":"A","cr_version":fail == 23 ? "" : "B"]
            } else if cmd.hasPrefix("lte_pci,") {
                precondition(cmd.components(separatedBy:",").contains("loginfo"))
                statusReads += 1
                if fail == 9 && (2...6).contains(statusReads) { throw URLError(.networkConnectionLost) }
                if fail == 10 && statusReads == 2 { return (Data("{}".utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!) }
                if statusReads == 2 && fail == 4 { throw URLError(.timedOut) }
                reply = ["network_type":"ENDC","net_select":fail == 7 ? "Only_LTE" : "LTE_AND_5G",
                         "loginfo":((statusReads >= 2 && fail == 5) || (statusReads == 2 && fail == 11)) ? " NO " : "ok"]
            } else {
                let body = String(decoding:req.httpBody!,as:UTF8.self)
                precondition(req.httpMethod == "POST" && url.path.hasSuffix("/goform_set_cmd_process"))
                // AD is always the MD5 form from service.js; a rejected
                // command is not resent in another form. fail1 rejects
                // LTE, fail2 rejects NR, fail23 has an empty cr_version
                // (different inner hash).
                let expectedAD = fail == 23
                    ? "AD=" + RouterProtocol.actionToken(inner:"A",firmware:"",rd:"C")
                    : "AD=8355574ccfa306137c31960060c24c96"
                // LOGOUT is session teardown from store.disconnect(),
                // not a band command: verify its AD, but keep it out
                // of the token/post pairing and post counts.
                if body.contains("goformId=LOGOUT") {
                    precondition(body.contains(expectedAD))
                    reply = ["result":"success"]
                    return (try JSONSerialization.data(withJSONObject:reply),
                            HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers)!)
                }
                precondition(tokens == posts.count + 1 && body.contains(expectedAD),
                             "AD sequence fail=\(fail) post=\(posts.count)")
                precondition((body.contains("goformId=BAND_SELECT") && body.contains("lte_band_mask=0x4")) ||
                             (body.contains("goformId=WAN_PERFORM_NR5G_BAND_LOCK") && body.contains("nr5g_band_mask=77")))
                posts.append(body)
                if fail == 22 { return (Data(#"{"result":"success","loginfo":"no"}"#.utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!) }
                if fail == 16 { throw URLError(.timedOut) }
                reply = ["result":fail == posts.count ? "0" : "success"]
            }
        }
        return (try JSONSerialization.data(withJSONObject:reply),
                HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:headers)!)
    }
}

@MainActor func verifyTransport() async throws {
    precondition(RouterProtocol.pci("0x1e",nr:false) == "30")
    precondition(RouterProtocol.pci("0d",nr:true) == "13")
    precondition(RouterProtocol.pci("ffff",nr:true) == nil)
    var draft = BandDraft()
    precondition(!draft.current.valid && !draft.bothReady)
    draft.current = .auto
    draft.current.toggle(3)
    draft.current.toggle(1)
    precondition(draft.current.title(false) == "B1 + B3" && !draft.current.automatic)
    draft.isNR = true
    precondition(!draft.current.valid)
    draft.current.toggle(77)
    precondition(draft.bothReady && draft.lte.values == [1,3])
    draft.current.toggle(77)
    precondition(!draft.current.valid && !draft.bothReady)
    precondition(BandChoice.saved("1,3",nr:false) == draft.lte)
    precondition(!BandChoice.saved("1,999",nr:false).valid)
    precondition(BandChoice.saved("AUTO",nr:true) == .auto)
    for nr in [false,true] {
        let d = BandDraft(isNR:nr)
        let full = d.common + d.extras
        precondition(Set(full).count == full.count && Set(full) == Set(nr ? RouterProtocol.nrBands : RouterProtocol.lteBands))
        for preset in d.presets.values { precondition(preset.isSubset(of:Set(full))) }
    }
    for fail in 0...23 {
        let fixture = Fixture(fail)
        let api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { request in try await fixture.respond(request) }
        do {
            try await api.login(password:"test-password")
            precondition(fail != 6)
        } catch RouterError.loginRejected where fail == 6 {
            await api.disconnect()
            continue
        }
        let details = try await api.info()
        let fields = try await api.status()
        let store = RouterStore()
        store.useSimulation(api,info:details,snapshot:fields)
        if fail == 3 {
            precondition(!store.canApply)
            do { try await api.setLTE([3],auto:false); preconditionFailure() }
            catch RouterError.incompatibleDevice {}
        } else if fail == 4 || fail == 5 {
            await store.refresh()
            precondition(!store.canApply && store.fields.isEmpty)
            if fail == 4 {
                await store.refresh()
                precondition(store.canApply)
            } else {
                // Contrary loginfo readings are tolerated up to the web
                // UI's four-strike counter, then the session ends and
                // capped recovery eventually gives up: the connection
                // must end, not loop forever.
                precondition(store.connected != nil && !store.canApply)
                for _ in 0..<20 where store.connected != nil { await store.refresh() }
                precondition(store.connected == nil && !store.polling)
            }
        } else if fail == 11 {
            // One contrary loginfo reading interrupts trust but does
            // not drop the session; the next ok reading recovers
            // without any re-login.
            await store.refresh()
            precondition(!store.canApply && store.connected != nil && store.polling)
            await store.refresh()
            precondition(store.canApply && store.connected != nil && store.polling)
            _ = try await api.status()
        } else if (9...10).contains(fail) {
            for _ in 0..<(fail == 9 ? 5 : 1) {
                await store.refresh()
                precondition(store.polling && !store.canApply && store.connected != nil)
            }
            await store.refresh()
            precondition(store.canApply && store.failedReads == 0 && store.polling)
        } else if (12...14).contains(fail) {
            let d = BandDraft(isNR:fail == 13,lte:BandChoice(values:[3]),nr:BandChoice(values:[77]))
            let id = fail == 14 ? UUID() : store.connected!.id
            await store.apply(BandRequest(router:id,draft:d,both:false,epoch:store.epoch))
            if fail != 14 { precondition(store.canApply && store.bandResult.contains("قبل الراوتر")) }
        } else if fail == 19 {
            let pending = BandRequest(router:store.connected!.id,draft:BandDraft(lte:BandChoice(values:[3])),both:false,epoch:store.epoch)
            store.setForeground(false)
            store.setForeground(true)
            await store.refresh()
            await store.apply(pending)
        } else if fail == 15 {
            store.setForeground(false)
            precondition(!store.canApply && !store.polling)
            store.setForeground(true)
            for _ in 0..<1000 where !store.canApply { try await Task.sleep(for:.milliseconds(5)) }
            precondition(store.canApply && store.polling)
        } else {
            await store.changeCombined(lte:[3],lteAuto:false,nr:fail == 8 ? [] : [77],nrAuto:false)
            if fail == 0 || fail == 23 { precondition(store.combinedResult.contains("EN-DC")) }
            // A rejected first command is not resent in another AD form.
            if fail == 1 { precondition(!store.combinedResult.contains("EN-DC")) }
            if fail == 2 { precondition(store.combinedResult.contains("لم يتأكد أمر 5G")) }
        }
        if fail == 14 {
            // Exercise the same entry as the gaming buttons with no sockets or router traffic.
            store.stopPolling()
            store.lastUpdate = Date()
            store.fields = ["network_type":"LTE","net_select":"Only_LTE","lte_rsrp":"-90",
                            "wan_active_band":"B3","wan_active_channel":"1300","lte_pci":"1e","stok":"DO-NOT-SAVE"]
            store.simulateProbe { $0 == 0 ? .timeout : .reply(25) }
            store.runProbe(.tcp,label:"desk")
            for _ in 0..<1000 where store.probing { try await Task.sleep(for:.milliseconds(10)) }
            precondition(!store.probing && store.gameRecords.count == 1)
            let saved = store.gameRecords[0]
            precondition(saved.kind == .tcp && saved.label == "desk" && saved.summary.failurePercent == 10)
            precondition(saved.context != nil && saved.summary.average == 25)
            let key = "gaming.v1." + store.connected!.id.uuidString
            let persisted = UserDefaults.standard.data(forKey:key)!
            precondition(!String(decoding:persisted,as:UTF8.self).contains("DO-NOT-SAVE"))
            store.simulateProbe { _ in .unavailable }
            store.lastUpdate = Date()
            store.runProbe(.tcp,label:"offline")
            for _ in 0..<1000 where store.probing { try await Task.sleep(for:.milliseconds(10)) }
            precondition(!store.probing && store.gameRecords.count == 1 && !store.probeMessage.isEmpty)
            store.fields["network_type"] = "ENDC"
            store.fields["net_select"] = "LTE_AND_5G"
            store.fields["nr5g_action_band"] = "n78"
            store.fields["nr5g_action_channel"] = "640000"
            store.fields["nr5g_pci"] = "1a"
            store.simulateProbe { _ in .reply(20) }
            store.lastUpdate = Date()
            store.runProbe(.tcp,label:"missing NR RSRP")
            for _ in 0..<1000 where store.probing { try await Task.sleep(for:.milliseconds(10)) }
            let incomplete = store.gameRecords.first
            precondition(store.gameRecords.count == 2 && incomplete?.samples.count == 10)
            precondition(incomplete?.context == nil && incomplete?.ranked(store.gameRecords).isEmpty == true)
            store.clearGames()
            precondition(UserDefaults.standard.data(forKey:key) == nil)
        }
        if fail == 19 {
            let old = store.epoch
            store.pathChanged(available:false)
            precondition(!store.canApply && !store.polling && store.epoch != old && store.connected == nil)
        }
        let count = await fixture.posts.count
        precondition(count == ([1,12,13,16].contains(fail) ? 1 : [0,2,22,23].contains(fail) ? 2 : 0))
        await store.disconnect()
        precondition(!store.canApply && store.connected == nil)
    }
    print("24 offline transport scenarios passed")
}

private actor RestoreWire {
    let omitProof:Bool
    let rejectNR:Bool
    init(omitProof:Bool = false, rejectNR:Bool = false,lte:String = "0x1",nr:String = "78") {
        self.omitProof = omitProof
        self.rejectNR = rejectNR
        self.lte = lte
        self.nr = nr
    }
    var lte: String
    var nr: String
    var writes = [String]()
    let boot = Fixture(0)
    func respond(_ req:URLRequest) async throws -> (Data,URLResponse) {
        let u = req.url!
        var body: [String:String] = [:]
        if req.httpMethod == "POST" && String(decoding:req.httpBody ?? Data(),as:UTF8.self).contains("goformId=LOGIN") {
            return try await boot.respond(req)
        } else if req.httpMethod == "POST" {
            let fields = URLComponents(string:"?" + String(decoding:req.httpBody!,as:UTF8.self))!.queryItems!
            if let value = fields.first(where:{$0.name=="lte_band_mask"})?.value {lte = value; writes.append("4G="+lte)}
            body = ["result":"success"]
            if let value = fields.first(where:{$0.name=="nr5g_band_mask"})?.value {
                writes.append("5G="+value)
                if rejectNR { body = ["result":"failure"] }
                else { nr = value }
            }
        } else if u.absoluteString.contains("lte_pci") {
            body = ["network_type":"ENDC","net_select":"LTE_AND_5G","loginfo":"ok","lte_band_lock":lte,"nr5g_band_mask":nr]
            if omitProof && writes.count >= 2 { body.removeValue(forKey:"loginfo") }
        } else {
            return try await boot.respond(req)
        }
        return (try JSONSerialization.data(withJSONObject:body),HTTPURLResponse(url:u,statusCode:200,httpVersion:nil,headerFields:nil)!)
    }
}

@MainActor func verifyIndependentRestore() async throws {
    for nrFirst in [false,true] {
        let wire = RestoreWire(), store = RouterStore(), api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await wire.respond($0) }
        try await api.login(password:"test-password")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        let id = store.connected!.id
        let combined = BandDraft(lte:BandChoice(values:[3]),nr:BandChoice(values:[77]))
        await store.apply(BandRequest(router:id,draft:combined,both:true,epoch:store.epoch))
        for nr in [nrFirst,!nrFirst] {
            let restored = nr ? store.previous?.nr : store.previous?.lte
            precondition(restored == (nr ? [78] : [1]),"other generation's restore point was replaced")
            var draft = BandDraft(isNR:nr)
            draft.current = BandChoice(values:restored!)
            await store.apply(BandRequest(router:id,draft:draft,both:false,epoch:store.epoch))
        }
        store.fields["network_type"] = "SA"
        store.fields["nr5g_nsa_band_lock"] = "78"
        store.fields["nr5g_sa_band_lock"] = "77"
        precondition(store.previous?.nr == nil)
        let writes = await wire.writes
        precondition(writes == ["4G=0x4","5G=77"] + (nrFirst ? ["5G=78","4G=0x1"] : ["4G=0x1","5G=78"]))
        await store.disconnect()
    }
    for (interrupted,wifiLoss) in [(1,false),(2,false),(1,true),(2,true)] {
        let wire = RestoreWire(), store = RouterStore(), api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { req in
            let reply = try await wire.respond(req)
            if req.httpMethod == "POST", await wire.writes.count == interrupted {
                if wifiLoss { await store.pathChanged(available:false) }
                else { await store.setForeground(false) }
            }
            return reply
        }
        try await api.login(password:"test-password")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        await store.applyAdvanced(.resetBands,router:store.connected!.id,confirmedEpoch:store.epoch)
        let count = await wire.writes.count
        precondition(count == interrupted && store.auditLTE == nil && store.auditNR == nil && store.previous == nil)
        if wifiLoss { precondition(store.connected == nil && !store.polling) }
        await store.disconnect()
    }
    // Reset never resends a generation already on the automatic mask.
    let lteAuto = try RouterProtocol.lteMask([],auto:true)
    let nrAuto = try RouterProtocol.nrMask([],auto:true)
    for (lte,nr,expected) in [(lteAuto,nrAuto,[String]()),(lteAuto,"78",["5G=" + nrAuto]),
                              ("0x1",nrAuto,["4G=" + lteAuto])] {
        let wire = RestoreWire(lte:lte,nr:nr), store = RouterStore(), api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await wire.respond($0) }
        try await api.login(password:"test-password")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        await store.applyAdvanced(.resetBands,router:store.connected!.id,confirmedEpoch:store.epoch)
        let writes = await wire.writes
        precondition(writes == expected,"reset resent a configured generation: \(writes)")
        if expected.isEmpty {
            precondition(store.advancedResult.contains("لم يُرسل أي أمر"))
            precondition(store.auditLTE == nil && store.auditNR == nil && store.previous == nil)
        }
        await store.disconnect()
    }
    print("Store: independent restore in both orders and background and Wi-Fi interruptions at each reset POST passed")
}

private actor BandDiscoveryFixture {
    enum Scenario: CaseIterable { case module, retry, missing, expired, different, noReadback, splitRequest, wrongModel
        case matchedThenDifferent, differentThenMatched, readFailureThenMatched }
    let scenario: Scenario
    private var serviceReads = 0
    private(set) var posts = 0
    private(set) var readbacks = 0
    init(_ scenario:Scenario) { self.scenario = scenario }

    func respond(_ request:URLRequest) throws -> (Data, URLResponse) {
        let url = request.url!
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let cmd = query.first { $0.name == "cmd" }?.value ?? ""
        func reply(_ data:Data, _ code:Int = 200, headers:[String:String] = [:]) -> (Data,URLResponse) {
            (data,HTTPURLResponse(url:url,statusCode:code,httpVersion:nil,headerFields:headers)!)
        }
        func text(_ value:String, _ code:Int = 200) -> (Data,URLResponse) {
            reply(Data(value.utf8),code)
        }
        func json(_ fields:[String:String], headers:[String:String] = [:]) throws -> (Data,URLResponse) {
            try reply(JSONSerialization.data(withJSONObject:fields),headers:headers)
        }
        if url.path.hasPrefix("/js/") {
            precondition(request.httpMethod == "GET")
            switch url.path {
            case "/js/service.js":
                serviceReads += 1
                if scenario == .expired { return text("",403) }
                if scenario == .retry && serviceReads == 1 { throw URLError(.timedOut) }
                return text("/* goformId: 'BAND_SELECT', lte_band_mask: value */ var online = true;")
            case "/js/main.js":
                return text("require(['js/settings/radio.js','https://invalid.invalid/js/remote.js','js/../escape.js']);")
            case "/js/settings/radio.js":
                if scenario == .retry && serviceReads == 1 { return text("",404) }
                if scenario == .splitRequest {
                    return text("function unrelated(){return {goformId:'BAND_SELECT'};} function settings(){return {is_gw_band:'0',gw_band_mask:'0',is_lte_band:'1',lte_band_mask:mask};}")
                }
                let command = scenario == .missing ? "'BAND_SELECT' + '_UNAVAILABLE'" : "'BAND_SELECT'"
                return text("function settings(e){return {goformId:\(command), is_gw_band:'0',gw_band_mask:'0',is_lte_band:'1',lte_band_mask:e.lte_band_mask}}")
            case "/js/config/config.js":
                return text("var firmwareConfig = {};")
            default:
                precondition(url.host == "192.168.0.1" && !url.path.contains("escape"))
                return text("",404)
            }
        }
        if cmd == "LD" { return try json(["LD":"TEST-CHALLENGE"]) }
        if request.httpMethod == "POST" && String(decoding:request.httpBody ?? Data(),as:UTF8.self).contains("goformId=LOGIN") {
            return try json(["result":"4"],headers:["Set-Cookie":"stok=sample; Path=/; HttpOnly"])
        }
        if cmd == "RD" { return try json(["RD":"C"]) }
        precondition(request.value(forHTTPHeaderField:"Cookie") == "stok=sample")
        if cmd.hasPrefix("hardware_version,") {
            return try json(["model_name":scenario == .wrongModel ? "MC888" : "MC801A","software_version":"BD_UKH3GMC801AV1.0.0B15"])
        }
        if cmd.hasPrefix("lte_pci,") {
            if posts > 0 { readbacks += 1 }
            var mask = posts == 0 || scenario == .different ? "0x5" : (scenario == .noReadback ? "" : "0x4")
            if posts > 0 {
                if scenario == .matchedThenDifferent && readbacks == 2 { mask = "0x5" }
                if scenario == .differentThenMatched && readbacks == 1 { mask = "0x5" }
                if scenario == .readFailureThenMatched && readbacks == 2 { throw URLError(.timedOut) }
            }
            return try json(["network_type":"LTE+","wan_active_band":"B3","wan_active_channel":"1300",
                             "lte_pci":"1e","lte_rsrp":"-91","wan_lte_ca":"ca_activated",
                             "lte_multi_ca_scell_info":"1,36,1,1,500,20",
                             "lte_band_lock":mask])
        }
        if cmd.hasPrefix("wa_inner_version,") { return try json(["wa_inner_version":"A","cr_version":"B"]) }
        let body = String(decoding:request.httpBody ?? Data(),as:UTF8.self)
        // Session teardown from store.disconnect(), not a band write.
        if body.contains("goformId=LOGOUT") { return try json(["result":"success"]) }
        precondition(request.httpMethod == "POST" && body.contains("goformId=BAND_SELECT") && body.contains("lte_band_mask=0x4"))
        posts += 1
        return try json(["result":"success"])
    }
}

@MainActor func verifyBandDiscoveryRegression() async throws {
    var unsafe = [String]()
    for scenario in BandDiscoveryFixture.Scenario.allCases {
        let router = try RouterAPI(address:"192.168.0.1")
        let fixture = BandDiscoveryFixture(scenario)
        await router.simulate { try await fixture.respond($0) }
        try await router.login(password:"test-password")
        let info = try await router.info()
        let current = try await router.status()
        let store = RouterStore()
        store.useSimulation(router,info:info,snapshot:current)
        let snapshot = RadioSnapshot(fields:current)
        precondition(BandAudit.configured(snapshot,nr:false) == [1,3] && BandAudit.active(snapshot,nr:false) == [1,3])
        var draft = BandDraft(lte:BandChoice(values:[1,3]))
        draft.current.toggle(1)
        precondition(draft.current.values == [3])
        func apply() async {
            await store.apply(BandRequest(router:store.connected!.id,draft:draft,both:false,epoch:store.epoch))
        }
        await apply()
        store.stopPolling()
        let first = await fixture.posts
        if scenario == .wrongModel {
            if first != 0 { unsafe.append(String(describing:scenario)) }
        } else {
            // The router itself reports lte_band_lock in every scenario, and
            // that reported mask is evidence the band command exists. JS
            // discovery outcomes (advertised module, retryable failure,
            // missing command, expired service file, split request shape)
            // must not gate a confirmed band change on a verified MC801A.
            precondition(first == 1, "A reported band-lock mask must allow one B3 POST: \(scenario)")
        }
        if scenario == .retry || scenario == .module {
            let readbacks = await fixture.readbacks
            precondition(readbacks == 1)
            precondition(BandAudit.configured(RadioSnapshot(fields:store.fields),nr:false) == [3])
            precondition(BandAudit.active(RadioSnapshot(fields:store.fields),nr:false) == [1,3])
            precondition(store.bandResult.contains("تم التطبيق: B3"))
        }
        if scenario == .different { precondition(store.bandResult.contains("القناع المطبّق: B1 + B3")) }
        if scenario == .noReadback { precondition(store.bandResult.contains("القراءة لم تؤكد القناع")) }
        if [.missing,.expired,.splitRequest].contains(scenario) {
            precondition(store.bandResult.contains("تم التطبيق: B3"),"Reported-mask evidence must complete the change: \(scenario)")
        }
        if scenario == .matchedThenDifferent {
            precondition(store.bandResult.contains("تم التطبيق: B3"))
            await store.refresh(); store.stopPolling()
            precondition(store.bandResult.contains("القناع المطبّق: B1 + B3"),"The banner did not follow a later different mask")
            await store.refresh(); store.stopPolling()
            precondition(store.bandResult.contains("تم التطبيق: B3"))
        }
        if scenario == .differentThenMatched {
            precondition(store.bandResult.contains("القناع المطبّق: B1 + B3"))
            await store.refresh(); store.stopPolling()
            precondition(store.bandResult.contains("تم التطبيق: B3"))
        }
        if scenario == .readFailureThenMatched {
            precondition(store.bandResult.contains("تم التطبيق: B3"))
            await store.refresh(); store.stopPolling()
            precondition(store.bandResult.contains("القراءة لم تؤكد القناع") && store.auditLTE == nil)
            await store.refresh(); store.stopPolling()
            precondition(store.bandResult.contains("تم التطبيق: B3"))
        }
        let finalPosts = await fixture.posts
        if [.matchedThenDifferent,.differentThenMatched,.readFailureThenMatched].contains(scenario) {
            precondition(finalPosts == 1)
        }
        await store.disconnect()
    }
    precondition(unsafe.isEmpty,"Unsafe POST: " + unsafe.joined(separator:", "))
    print("Band discovery and B1+B3 → B3 regression checks passed")
}

private actor RestartFixture {
    enum Scenario: CaseIterable { case returns, lostReply, timeout, session, moved, refused, continuous, differentDevice, keysBeforePost, emptyStatus }
    let scenario: Scenario
    var onWrite: (@Sendable () async -> Void)?
    private(set) var posts = 0
    private(set) var readsAfterPost = 0
    private(set) var lockPosts = 0
    private var failedKeys = false
    private var neighborSample = "1300,30,-10,-92;500,160,-12,-95"
    func serveNeighbors(_ sample:String) { neighborSample = sample }
    init(_ scenario:Scenario) { self.scenario = scenario }
    func setOnWrite(_ action:@escaping @Sendable () async -> Void) { onWrite = action }

    func respond(_ req:URLRequest) async throws -> (Data,URLResponse) {
        let url = req.url!
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let cmd = query.first { $0.name == "cmd" }?.value ?? ""
        var reply:[String:String] = [:]
        var headers:[String:String] = [:]
        var status = 200
        if url.path.hasPrefix("/js/") {
            let source = url.path == "/js/service.js" ? "function restart(){return {goformId:'REBOOT_DEVICE'}}function lock(e){return {isTest:ci,goformId:'LTE_LOCK_CELL_SET',lte_pci_lock:e.lte_pci_lock,lte_earfcn_lock:e.lte_earfcn_lock}}" : ""
            return (Data(source.utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!)
        }
        if cmd == "LD" {
            reply = ["LD":"TEST-CHALLENGE"]
        } else if req.httpMethod == "POST" && String(decoding:req.httpBody ?? Data(),as:UTF8.self).contains("goformId=LOGIN") {
            reply = ["result":"4"]
            headers = ["Set-Cookie":"stok=sample; Path=/; HttpOnly"]
        } else if cmd == "RD" {
            reply = ["RD":"C"]
        } else if cmd.hasPrefix("hardware_version,") {
            reply = ["model_name":"MC801A","software_version":scenario == .differentDevice && posts > 0 ? "Other" : "Fixture"]
        } else if cmd.hasPrefix("apn_mode,") {
            precondition(req.httpMethod == "GET" && !cmd.contains("passwd") && !cmd.contains("password"))
            reply = ["wan_apn":"mobile.example","wifi_access_sta_num":"4","simcard_roam":"Home","ppp_passwd":"DO-NOT-SHOW"]
        } else if cmd.hasPrefix("wa_inner_version,") {
            if scenario == .keysBeforePost { failedKeys = true; throw URLError(.timedOut) }
            reply = ["wa_inner_version":"A","cr_version":"B"]
        } else if cmd.hasPrefix("lte_pci,") {
            if posts > 0 || failedKeys {
                readsAfterPost += 1
                if scenario == .emptyStatus && readsAfterPost == 1 {
                    return (Data("{}".utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!)
                }
                if scenario == .timeout ||
                    (readsAfterPost == 1 && [Scenario.returns,.lostReply,.differentDevice,.keysBeforePost].contains(scenario)) {
                    throw URLError(.cannotConnectToHost)
                }
                if scenario == .session { status = 403 }
            }
            precondition(req.httpMethod == "GET" && cmd.contains("ngbr_cell_info"))
            reply = ["network_type":"LTE","wan_active_band":"B3","wan_active_channel":"1300","lte_pci":"1e",
                     "lte_rsrp":"-92","loginfo":"ok","ngbr_cell_info":neighborSample]
        } else {
            precondition(req.httpMethod == "POST")
            let body = String(decoding:req.httpBody ?? Data(),as:UTF8.self)
            if body.contains("goformId=LOGOUT") {
                // Session teardown from store.disconnect().
                reply = ["result":"success"]
            } else if body.contains("goformId=LTE_LOCK_CELL_SET") {
                precondition(body.contains("lte_pci_lock=160") && body.contains("lte_earfcn_lock=500"))
                lockPosts += 1
                reply = ["result":"success"]
            } else {
                precondition(body.contains("goformId=REBOOT_DEVICE"))
                posts += 1
                await onWrite?()
                if scenario == .lostReply { throw URLError(.timedOut) }
                reply = ["result":scenario == .refused ? "failure" : "success"]
            }
        }
        return (try JSONSerialization.data(withJSONObject:reply),
                HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:headers)!)
    }
}

@MainActor func verifyAdministrationAndRestart() async throws {
    var falseReturns = [String]()
    for scenario in RestartFixture.Scenario.allCases {
        let fixture = RestartFixture(scenario)
        let api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await fixture.respond($0) }
        try await api.login(password:"fixture")
        let details = try await api.info()
        let fields = try await api.status()
        let store = RouterStore()
        store.useSimulation(api,info:details,snapshot:fields)
        await store.readAdministration()
        precondition(store.administration?.text("wan_apn") == "mobile.example")
        precondition(store.administration?.count("wifi_access_sta_num") == "4")
        precondition(store.administration?.text("ppp_passwd") == nil)
        if scenario == .returns {
            await fixture.serveNeighbors("900,230,-10,-92")
            await store.refresh()
            precondition(store.displayedNeighborRows.map(\.id) == ["900-230"])
            await fixture.serveNeighbors("1300,30,-10,-92;500,160,-12,-95")
            store.startScan()
            for _ in 0..<500 where store.neighbors.isEmpty { try await Task.sleep(for:.milliseconds(10)) }
            precondition(store.neighbors.map(\.pci) == [160])
            precondition(Set(store.neighborLog.entries.map(\.id)) == ["900-230","500-160"])
            let scanPosts = await fixture.posts
            precondition(scanPosts == 0)
            await fixture.serveNeighbors("38650,320,-11,-94")
            await store.refresh()
            let display = Set(store.displayedNeighborRows.map(\.id))
            precondition(display == ["500-160","38650-320"],"The scan view must contain both readings")
            store.finishScan()
            await fixture.serveNeighbors("500,160,broken,unknown")
            await store.refresh()
            precondition(store.neighborReading?.cells.first?.id == "500-160")
            precondition(!store.canLockNeighbor("500-160"),"Malformed measurements must block neighbor lock")
            await store.discoverAdvanced()
            await store.applyAdvanced(.lteCell(160,500,false),router:store.connected!.id,confirmedEpoch:store.epoch,
                                      observedNeighbor:"500-160")
            let lockPosts = await fixture.lockPosts
            precondition(lockPosts == 0)
        }
        await store.discoverAdvanced()
        if scenario == .returns {
            let route = WiFiRoute(index:4,address:0xc0a80002,mask:0xffffff00,gateways:[])
            store.observeWiFi(.usable(route))
            await fixture.setOnWrite { await store.observeWiFi(.usable(route)) }
        }
        if scenario == .moved { await fixture.setOnWrite { await store.pathChanged(available:true) } }
        await store.applyAdvanced(.reboot,router:store.connected!.id,confirmedEpoch:store.epoch)
        let posts = await fixture.posts
        precondition(posts == (scenario == .keysBeforePost ? 0 : 1))
        switch scenario {
        case .returns, .lostReply:
            precondition(store.restartResult.contains("عادت قراءة الراوتر") && store.lastUpdate != nil)
        case .timeout: precondition(store.restartResult.contains("انتهت المهلة"))
        case .session: precondition(store.restartResult.contains("جلسة الإدارة") && store.connected == nil)
        case .differentDevice: precondition(store.restartResult.contains("لم تتطابق") && store.connected == nil)
        case .moved: precondition(store.restartResult.contains("تغير الاتصال") && store.connected == nil)
        case .refused: precondition(store.restartResult.contains("لم يؤكد الراوتر نجاح العملية"))
        case .continuous: precondition(store.restartResult.contains("لم يتأكد حدوث إعادة التشغيل"))
        case .keysBeforePost:
            if !store.restartResult.contains("لم يُرسل طلب إعادة التشغيل") || store.diagnosticReport.events.contains(where:{ $0.state == .returned }) {
                falseReturns.append("keysBeforePost")
            }
        case .emptyStatus:
            if !store.restartResult.contains("لم يتأكد حدوث إعادة التشغيل") || store.diagnosticReport.events.contains(where:{ $0.state == .returned }) {
                falseReturns.append("emptyStatus")
            }
        }
        await store.disconnect()
    }
    precondition(falseReturns.isEmpty,"Restart was incorrectly inferred in " + falseReturns.joined(separator:", "))
    print("Administration filtering and ten restart scenarios passed (zero POST before dispatch failure, one afterward)")
}

@MainActor func verifyNeighborLockSchemaAndDisplayedReading() async throws {
    let cases: [(name:String,scan:String?,latest:String,allowed:Bool)] = [
        ("contradictory fifth field",nil,"500,160,-12,-95,NR",false),
        ("extra columns",nil,"500,160,-12,-95,broken,unknown",false),
        ("numeric fifth field",nil,"500,a0,-12,-95,19",true),
        ("documented four columns",nil,"500,a0,-12,-95",true),
        ("empty fifth field",nil,"500,160,-12,-95,",false),
        ("non-finite fifth field",nil,"500,160,-12,-95,NaN",false),
        ("invalid scan row, valid latest","500,160,broken,unknown","500,a0,-11,-94",false),
        ("valid scan row, invalid latest","500,a0,-11,-94","500,160,broken,unknown",false),
        ("valid scan row and valid latest","500,a0,-11,-94","500,a0,-12,-95,19",true),
        ("ambiguous PCI, valid format",nil,"500,160,-12,-95,19",false)
    ]
    var mismatches = [String]()
    for sample in cases {
        let fixture = RestartFixture(.continuous)
        let api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await fixture.respond($0) }
        try await api.login(password:"fixture")
        let info = try await api.info()
        let fields = try await api.status()
        let store = RouterStore()
        store.useSimulation(api,info:info,snapshot:fields)
        await store.discoverAdvanced()
        precondition(store.capabilities.lteCell)

        if let historical = sample.scan {
            await fixture.serveNeighbors(historical)
            store.startScan()
            for _ in 0..<500 where store.neighbors.isEmpty {
                try await Task.sleep(for:.milliseconds(10))
            }
            precondition(store.neighbors.map(\.id) == ["500-160"])
            store.finishScan()
        }
        await fixture.serveNeighbors(sample.latest)
        await store.refresh()
        for _ in 0..<1000 where store.refreshing { try await Task.sleep(for:.milliseconds(5)) }
        precondition(store.canApply)
        let id = "500-160"
        guard let displayed = store.displayedNeighbor(id), let current = store.neighborReading?.cells.first else {
            preconditionFailure("Both observations must remain visible to the store")
        }
        precondition(current.id == id && current.pci == 160 && current.channel == 500)
        if sample.name == "invalid scan row, valid latest" {
            precondition(!displayed.isLockable && current.isLockable)
        }
        if sample.name == "valid scan row, invalid latest" {
            precondition(displayed.isLockable && !current.isLockable)
        }

        let enabled = store.canLockNeighbor(id)
        await store.applyAdvanced(.lteCell(160,500,false),router:store.connected!.id,confirmedEpoch:store.epoch,observedNeighbor:id)
        let posts = await fixture.lockPosts
        if enabled != sample.allowed || posts != (sample.allowed ? 1 : 0) {
            mismatches.append(sample.name)
        }
        print("Neighbor lock: \(sample.name); enabled \(enabled); POST \(posts)")
        await store.disconnect()
    }
    precondition(mismatches.isEmpty,"Unexpected neighbor lock eligibility: " + mismatches.joined(separator:", "))
}

// Static text from the reported authenticated B11 interface. The combining wrapper,
// regular expression and all status/transport responses below are synthetic.
enum B11 {
    static let lte = #"var n={};return n.isTest=ci,n.goformId="BAND_SELECT",n.is_gw_band=e.is_gw_band,n.gw_band_mask=e.gw_band_mask,n.is_lte_band=e.is_lte_band,n.lte_band_mask=e.lte_band_mask,n}function t(e){return e||ui}return s(arguments,{},e,t,null,!0)"#
    static let reboot = #"var n={};return n.isTest=ci,n.goformId="REBOOT_DEVICE",n}function t(e){return e||ui}return s(arguments,{},e,t,null,!0)"#
    static let nr = #"function x_(){function e(e,t){var n={};return n.isTest=ci,n.goformId="WAN_PERFORM_NR5G_BAND_LOCK",n.nr5g_band_mask=e.nr5g_band_mask,n}function t(e){return e||ui}return s(arguments,{},e,t,null,!0)}"#
    // The supplied LTE and restart excerpts start inside the inner function.
    // Only test fixtures supply their missing opening scope, never the reader.
    static func wrapped(_ excerpt:String) -> String { "function a(){function e(e,t){" + excerpt + "}" }
    static let prefix = #"var path=/^https?:\/\//i;"#
    static let service = "function a(){function e(e,t){" + lte + "}function b(){function e(e,t){" + reboot + "}" + nr
    static let info = ["model_name":"MC801A","hardware_version":"MC801AHW-1.0.0",
                       "web_version":"WEB_UKH3GMC801A1V1.0.0B11","software_version":"",
                       "wa_inner_version":"BD_UKH3GMC801AV1.0.0B15"]
    static func invalid() -> [String] {
        func edit(_ old:String,_ new:String) -> String {
            precondition(lte.contains(old))
            return wrapped(lte.replacingOccurrences(of:old,with:new))
        }
        return [
            edit("n.lte_band_mask","x.lte_band_mask"), edit("e.lte_band_mask","x.lte_band_mask"),
            edit("e.lte_band_mask","e.gw_band_mask"), edit("e.lte_band_mask","get(e)"),
            edit("n.lte_band_mask","n}function other(e){return n.lte_band_mask"),
            edit("n.lte_band_mask","n.is_lte_band=e.is_lte_band,n.lte_band_mask"),
            edit("n.lte_band_mask","n.goformId='OTHER',n.lte_band_mask"),
            edit("n.lte_band_mask","n.unknown=e.unknown,n.lte_band_mask"),
            edit("n}function","x}function"),edit("return n.isTest","return\nn.isTest"),
            edit("var n={}","var n=get()"),edit(#""BAND_SELECT""#,#""BAND_SELECT"+suffix"#),
            "/*" + service + "*/","//" + service, "'" + service + "'", "/" + service + "/g",
            "const r=/goformId=\"REBOOT_DEVICE\",/;", "const t=" + String(UnicodeScalar(96)) + service + String(UnicodeScalar(96)),
            nr.replacingOccurrences(of:"n.nr5g_band_mask",with:"x.nr5g_band_mask"),
            wrapped(reboot.replacingOccurrences(of:",n}function",with:",other}function")),
            #"function e(e,t){var n={};return n.isTest=ci,n.goformId="REBOOT_DEVICE",n.goformId="OTHER",n}"#
        ]
    }
}

@MainActor func verifyB11() async throws {
    func parse(_ js:String,config:String = "") -> RouterCapabilities { .from(service:js,config:config) }
    var failed = [String]()
    precondition(!parse(B11.lte).inspected && !parse(B11.reboot).reboot)
    if !parse(B11.wrapped(B11.lte)).lteBands { failed.append("B11 LTE") }
    if !parse(B11.nr).nrBands { failed.append("B11 NR") }
    if !parse(B11.wrapped(B11.reboot)).reboot { failed.append("B11 reboot") }
    if !parse(B11.prefix + B11.service).reboot { failed.append("minified reboot after regexp") }
    for (index,js) in B11.invalid().enumerated() {
        let result = parse(js)
        if result.lteBands || result.nrBands || result.reboot { failed.append("invalid \(index)") }
    }
    let split = B11.lte.components(separatedBy:"n.is_lte_band")
    precondition(!RouterCapabilities.from(service:split[0],config:"",modules:["n.is_lte_band" + split[1]]).lteBands)
    precondition(RouterProtocol.isTarget(B11.info))
    var wrong = B11.info
    wrong["model_name"] = "MC801A1"
    precondition(!RouterProtocol.isTarget(wrong))
    let modeService = "function mode(){return {goformId:'SET_BEARER_PREFERENCE'}}"
    let config = #"var x={OTHER_AUTO_MODES:[{value:'Only_WCDMA'}],AUTO_MODES:[{value:'Only_LTE'},{value:"LTE_AND_5G"}]}"#
    if RouterCapabilities.from(service:modeService,config:config).modes != [.lte,.nsa] { failed.append("wrong AUTO_MODES key") }
    for untrusted in ["AUTO_MODES:unknown,other:[{value:'Only_WCDMA'}]", "AUTO_MODES:[{value:'Only_WCDMA'+suffix}]",
                      "AUTO_MODES:[{value:'Only_LTE'}];AUTO_MODES:[{value:'Only_WCDMA'}]", "/* AUTO_MODES:[{value:'Only_LTE'}] */"] {
        if !RouterCapabilities.from(service:modeService,config:untrusted).modes.isEmpty { failed.append("ambiguous mode list") }
    }
    precondition(RouterCapabilities.from(service:B11.service,config:config).modes.isEmpty)
    // Real MC801A wrapper shapes from the owner's service.js: the
    // bearer command renames e.strBearerPreference, and the LTE cell
    // lock returns an object literal with a success-mapping handler.
    let bearer = #"function P(){function e(e,t){var n={};return n.isTest=ci,n.goformId="SET_BEARER_PREFERENCE",n.BearerPreference=e.strBearerPreference,n}function t(e){return e||ui}return s(arguments,{},e,t,null,!0)}"#
    let bearerCap = parse(bearer)
    if !bearerCap.modeCommand || bearerCap.modes != NetworkMode.documented { failed.append("real bearer wrapper") }
    if parse(bearer,config:config).modes != [.lte,.nsa] { failed.append("parsed AUTO_MODES wins over fallback") }
    let bearerWrongSource = bearer.replacingOccurrences(of:"e.strBearerPreference",with:"e.BearerPreference")
    if parse(bearerWrongSource).modeCommand { failed.append("bearer wrong source accepted") }
    let bearerExtra = bearer.replacingOccurrences(of:",n}function t",with:",n.extra=e.extra,n}function t")
    if parse(bearerExtra).modeCommand { failed.append("bearer extra field accepted") }
    let cell = #"function X_(){function e(e){return{isTest:ci,goformId:"LTE_LOCK_CELL_SET",lte_pci_lock:e.lte_pci_lock,lte_earfcn_lock:e.lte_earfcn_lock}}function t(e){return e&&"success"==e.result?e:ui}return s(arguments,{},e,t,null,!0)}"#
    if !parse(cell).lteCell { failed.append("real LTE cell wrapper") }
    let cellWrong = cell.replacingOccurrences(of:"e.lte_earfcn_lock",with:"e.lte_pci_lock")
    if parse(cellWrong).lteCell { failed.append("LTE cell wrong forwarding accepted") }
    precondition(failed.isEmpty,"B11 regression: \(failed)")
    print("B11 service declarations passed including \(B11.invalid().count) negative fixtures")
}

private actor B11Wire {
    enum Sample: CaseIterable {
        case service, restart, moduleRestart, unannounced, missing, timeout, oversized, html, invalidUTF8, badSyntax, http, expired
        case decoys, noNRReadback, differentNR, declined
    }
    var sample:Sample
    let fallback = RestartFixture(.returns)
    var lte = "0x5", nr = "77"
    var writes = [String]()
    var serviceReads = 0
    init(_ sample:Sample) { self.sample = sample }
    func change(to value:Sample) { sample = value }
    func respond(_ req:URLRequest) async throws -> (Data,URLResponse) {
        let url = req.url!
        let cmd = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "cmd" }?.value ?? ""
        func response(_ data:Data, _ status:Int = 200, _ mime:String = "application/javascript") -> (Data,URLResponse) {
            (data,HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:["Content-Type":mime])!)
        }
        func json(_ fields:[String:String]) throws -> (Data,URLResponse) {
            try response(JSONEncoder().encode(fields),200,"application/json")
        }
        if url.path.hasPrefix("/js/") {
            precondition(req.httpMethod == "GET" && req.value(forHTTPHeaderField:"Cookie") == "stok=sample")
            precondition(url.host == "192.168.0.1" && url.query == nil)
            if url.path == "/js/service.js" {
                serviceReads += 1
                switch sample {
                case .missing: return response(Data(),404)
                case .unannounced: return response(Data("var online=true;".utf8))
                case .restart: return response(Data((String(repeating:"var k=1/2;",count:16000) + B11.prefix + B11.service).utf8))
                case .timeout: throw URLError(.timedOut)
                case .oversized: return response(Data(repeating:32,count:4_000_001))
                case .html: return response(Data(("\u{FEFF}<html>" + B11.service + "</html>").utf8),200,"text/html")
                case .invalidUTF8: return response(Data([255]))
                case .http: return response(Data(),503)
                case .expired: return response(Data(),403)
                case .badSyntax: return response(Data((B11.service + "/* unfinished").utf8))
                case .moduleRestart:
                    let service = B11.service.replacingOccurrences(of:"REBOOT_DEVICE",with:"UNRELATED")
                    return response(Data(service.utf8))
                case .decoys: return response(Data(B11.invalid().joined(separator:";\n").utf8))
                default: return response(Data((B11.prefix + B11.service).utf8),200,"text/plain")
                }
            }
            if sample == .moduleRestart && url.path == "/js/main.js" { return response(Data(B11.wrapped(B11.reboot).utf8)) }
            return response(Data(),404)
        }
        if cmd.hasPrefix("hardware_version,") { return try json(B11.info) }
        if cmd == "RD" { return try json(["RD":"C"]) }
        if cmd.hasPrefix("wa_inner_version,") { return try json(["wa_inner_version":B11.info["wa_inner_version"]!,"cr_version":"B"]) }
        if cmd.hasPrefix("lte_pci,") && !writes.contains("restart") {
            let reported = sample == .noNRReadback && !writes.isEmpty ? "" : (sample == .differentNR ? "77" : nr)
            return try json(["network_type":"ENDC","net_select":"LTE_AND_5G","nr5g_action_band":"n77",
                             "nr5g_action_channel":"656640","Z5g_rsrp":"-101","nr5g_nsa_band_lock":reported,
                             "wan_active_band":"B3","wan_active_channel":"1300","lte_pci":"1e","lte_rsrp":"-91",
                             "wan_lte_ca":"ca_activated","lte_multi_ca_scell_info":"1,30,1,1,500,20",
                             "lte_band_lock":lte,"loginfo":"ok"])
        }
        if req.httpMethod == "POST" {
            let body = String(decoding:req.httpBody!,as:UTF8.self)
            let pairs = URLComponents(string:"?" + body)!.queryItems!.map { ($0.name,$0.value ?? "") }
            let p = Dictionary(uniqueKeysWithValues:pairs)
            if p["goformId"] == "LOGIN" { return try await fallback.respond(req) }
            precondition(p["isTest"] == "false" &&
                             p["AD"] == RouterProtocol.actionToken(inner:B11.info["wa_inner_version"]!,firmware:"B",rd:"C"))
            switch p["goformId"] {
            case "LOGOUT":
                // Session teardown from store.disconnect(), not a
                // settings write: AD/isTest verified above, and it
                // must not enter the writes asserted by scenarios.
                precondition(p.count == 3)
                return try json(["result":"success"])
            case "REBOOT_DEVICE":
                precondition(p.count == 3)
                writes.append("restart")
                return try await fallback.respond(req)
            case "BAND_SELECT":
                precondition(p.count == 7 && p["is_gw_band"] == "0" && p["gw_band_mask"] == "0" && p["is_lte_band"] == "1")
                writes.append(p["lte_band_mask"]!)
                if sample != .declined { lte = p["lte_band_mask"]! }
            case "WAN_PERFORM_NR5G_BAND_LOCK":
                precondition(p.count == 4)
                nr = p["nr5g_band_mask"]!
                writes.append(nr)
            default: preconditionFailure("Unexpected write")
            }
            return try json(["result":sample == .declined ? "failure" : "success"])
        }
        return try await fallback.respond(req)
    }
}

@MainActor func verifyB11Entry() async throws {
    var failed = [String]()
    for sample in B11Wire.Sample.allCases {
        let wire = B11Wire(sample), store = RouterStore(), api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await wire.respond($0) }
        try await api.login(password:"fixture")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        let id = store.connected!.id
        func submit(_ draft:BandDraft) async {
            await store.apply(BandRequest(router:id,draft:draft,both:false,epoch:store.epoch))
        }
        await store.discoverAdvanced()
        let scans = await wire.writes
        precondition(scans.isEmpty)
        let cap = store.capabilities
        precondition(RouterProtocol.firmwareLabel(info) == B11.info["wa_inner_version"])
        let expected:[B11Wire.Sample:ServiceRead] = [.expired:.expired,.missing:.missing,.timeout:.unavailable,.oversized:.oversized,.invalidUTF8:.encoding,.badSyntax:.malformed,.html:.wrongContent,.http:.http(503)]
        precondition(cap.serviceRead == (expected[sample] ?? .read),"Unexpected service diagnosis for \(sample) \(cap.serviceRead)")
        precondition(!store.restartHint.contains("stok") && !store.restartHint.contains("192.168"))
        if sample == .unannounced { precondition(cap.inspected && !store.canRestart && cap.restartEvidence.contains("لم يظهر")) }
        if ![.service,.restart,.moduleRestart,.noNRReadback,.differentNR,.declined].contains(sample) {
            if cap.reboot || cap.lteBands || cap.nrBands { failed.append("false support \(sample)") }
            if sample == .badSyntax && cap.inspected { failed.append("invalid JS marked inspected") }
            if sample == .decoys || sample == .unannounced {
                await submit(BandDraft(lte:BandChoice(values:[3])))
                await submit(BandDraft(isNR:true,nr:BandChoice(values:[78])))
                await store.applyAdvanced(.reboot,router:id,confirmedEpoch:store.epoch)
            }
            let blocked = await wire.writes
            precondition(blocked == ([.decoys,.unannounced].contains(sample) ? ["0x4","78"] : []),
                         "band mask evidence fallback \(sample) \(blocked)")
            await store.disconnect()
            continue
        }
        if !cap.reboot || !cap.lteBands || !cap.nrBands { failed.append("missed \(sample)") }
        precondition(!cap.lteCell && !cap.nrCell && !cap.dns && cap.modes.isEmpty)
        if sample == .service {
            let snapshot = RadioSnapshot(fields:store.fields)
            precondition(snapshot.lte == "B3" && snapshot.nr == "n77" && snapshot.secondary.first?.band == 1)
            precondition(BandAudit.active(snapshot,nr:false) == [1,3])
            for removed in [1,3] {
                var draft = BandDraft(lte:BandChoice(values:BandAudit.configured(RadioSnapshot(fields:store.fields),nr:false)!))
                draft.current.toggle(removed)
                await submit(draft)
                precondition(store.bandResult.contains(removed == 1 ? "تم التطبيق: B3" : "تم التطبيق: B1"))
                precondition(store.previous?.lte == [1,3])
                await submit(BandDraft(isNR:true,nr:BandChoice(values:[78])))
                precondition(store.bandResult.contains("تم التطبيق: n78") && store.previous?.lte == [1,3])
                await submit(BandDraft(lte:BandChoice(values:store.previous!.lte!)))
                precondition(store.previous?.nr == [77])
                await submit(BandDraft(isNR:true,nr:BandChoice(values:store.previous!.nr!)))
            }
            let writes = await wire.writes, reads = await wire.serviceReads
            precondition(writes == ["0x4","78","0x5","77","0x1","78","0x5","77"] && reads == 1)
            await wire.change(to:.expired)
            await store.discoverAdvanced()
            store.stopPolling()
            // A 403 during discovery ends that session and recovery
            // re-logs in; known capabilities are retained, writes stay
            // blocked until the identity-verified poll re-proves trust.
            if store.canApply || store.connected == nil || !store.capabilities.reboot { failed.append("stale capability after 403") }
        } else if sample == .moduleRestart || sample == .restart {
            precondition(store.canRestart && cap.rebootInModule == (sample == .moduleRestart))
            let old = store.epoch
            await store.applyAdvanced(.reboot,router:id,confirmedEpoch:old - 1)
            let before = await wire.writes
            precondition(before.isEmpty)
            store.lastUpdate = Date().addingTimeInterval(-15)
            precondition(!store.canRestart && store.restartHint.contains("حديثة"))
            store.lastUpdate = Date()
            await store.applyAdvanced(.reboot,router:id,confirmedEpoch:store.epoch)
            let writes = await wire.writes
            if writes != ["restart"] || !store.restartResult.contains("عادت قراءة الراوتر") { failed.append("module restart") }
        } else if sample == .declined {
            await submit(BandDraft(lte:BandChoice(values:[3])))
            let declinedWrites = await wire.writes
            precondition(declinedWrites.count == 1 && !store.bandResult.contains("تم التطبيق") && store.previous?.lte == nil)
        } else {
            await submit(BandDraft(isNR:true,nr:BandChoice(values:[78])))
            let writes = await wire.writes
            precondition(writes == ["78"] && !store.bandResult.contains("تم التطبيق"))
            precondition(store.bandResult.contains(sample == .differentNR ? "القناع المطبّق: n77" : "القراءة لم تؤكد القناع"))
        }
        await store.disconnect()
    }
    precondition(failed.isEmpty,"B11 entry: \(failed)")
    print("B11 entry: \(B11Wire.Sample.allCases.count) offline scan, confirmation, readback, restore and restart scenarios passed")
}

// The service, status, key and POST paths all use the offline B11 transport.
// Preserve the original fixtures above so the wrapper can be varied independently.
@MainActor func verifyB11BindingAndSecondStep() async throws {
    let module = "define(function(){" + B11.service + "return {lte:a,reboot:b,nr:x_}})"
    let detected = RouterCapabilities.from(service:module,config:"")
    precondition(detected.lteBands && detected.nrBands && detected.reboot)
    let literal = "function write(e){return {goformId:'BAND_SELECT',is_lte_band:1,is_gw_band:0,gw_band_mask:0,lte_band_mask:e.lte_band_mask}}"
    let other = "function write(e){return {goformId:'OTHER'}}"
    let lteAuto = try RouterProtocol.lteMask([],auto:true)
    let nrAuto = try RouterProtocol.nrMask([],auto:true)
    let cases:[(String,[String])] = [
        // Band commands also accept the router's own reported band-lock
        // mask as evidence, so a JS shape the parser rejects no longer
        // bricks band changes on a verified MC801A. Restart stays gated.
        ("lteDuplicate",["0x4"]),("lteReplace",["0x4"]),("nrDuplicate",["78"]),("nrReplace",["78"]),
        ("restartDuplicate",[]),("restartReplace",[]),("lteWrongReference",["0x4"]),("lteShadowAfter",["0x4"]),
        ("lteLiteralDuplicate",["0x4"]),("lteLiteralReplace",["0x4"]),("lteLiteralExport",["0x4"]),
        ("lteNative",["0x4"]),("nrNative",["78"]),("nrThird",[]),("nrPartial",["78"]),
        ("nrSameHex",["78"]),("nrBadHex",[]),("nrChanged",[]),
        ("dualThird",["0x4"]),("dualOld",["0x4","78"]),("dualSameHex",["0x4","78"]),
        ("dualPartial",["0x4","78"]),("dualSwitched",["0x4"]),("dualNoMasks",["0x4","78"]),
        ("dualNoLTE",["0x4","78"]),("dualAfterReauth",["0x4"]),("dualStaleReceipt",["0x4"]),
        ("resetThird",[lteAuto]),("resetExpected",[lteAuto,nrAuto]),("resetOld",[lteAuto,nrAuto])
    ]
    var failures = [String]()
    for (name,expected) in cases {
        let api = try RouterAPI(address:"192.168.0.1"), wire = B11Wire(.service), store = RouterStore()
        await api.simulate { req in
            let url = req.url!
            let cmd = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first { $0.name == "cmd" }?.value ?? ""
            if url.path == "/js/service.js" {
                var js = B11.prefix + B11.service
                let inner = name.hasPrefix("restart") ? B11.reboot : name.hasPrefix("nr") ? B11.nr : B11.lte
                let change = name.hasSuffix("Duplicate") ? "function e(e,t){return {goformId:'OTHER'}}" : "e=function(e,t){return {goformId:'OTHER'}};"
                switch name {
                case "lteLiteralDuplicate": js = "function module(){" + literal + other + "return write}"
                case "lteLiteralReplace": js = "var write=" + literal + ";write=function(e){return {goformId:'OTHER'}};"
                case "lteLiteralExport": js = "function module(){" + literal + "return write}"
                case "lteWrongReference": js = js.replacingOccurrences(of:"{},e,t,null",with:"{},unused,t,null")
                case "lteShadowAfter": js = B11.wrapped(B11.lte + ";function e(e,t){return {goformId:'OTHER'}}")
                default:
                    if name.hasSuffix("Duplicate") || name.hasSuffix("Replace") {
                        js = js.replacingOccurrences(of:inner,with:inner.replacingOccurrences(of:"}function t(",with:"}" + change + "function t("))
                    }
                }
                return (Data(js.utf8),HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:["Content-Type":"application/javascript"])!)
            }
            let response = try await wire.respond(req)
            let keys = cmd.hasPrefix("wa_inner_version,")
            guard keys || cmd.hasPrefix("lte_pci,") else { return response }
            let sentLTE = await wire.writes.count > 0
            var f = try JSONDecoder().decode([String:String].self,from:response.0)
            f["lte_band_lock"] = await wire.lte
            f["nr5g_nsa_band_lock"] = await wire.nr
            f["nr5g_sa_band_lock"] = "41"
            f["network_type"] = "ENDC"; f["net_select"] = "LTE_AND_5G"
            if keys && (sentLTE || name.hasPrefix("nr")) {
                switch name {
                case "dualThird","nrThird","resetThird": f["lte_band_lock"] = "0x1"
                case "dualOld","resetOld": f["lte_band_lock"] = "0x5"
                case "dualSameHex": f["lte_band_lock"] = " 0X0004 "
                case "nrSameHex": f["lte_band_lock"] = "0005"
                case "nrBadHex": f["lte_band_lock"] = "0x+5"
                case "nrChanged": f["nr5g_nsa_band_lock"] = "40"
                case "dualPartial","nrPartial": f["network_type"] = nil; f["net_select"] = nil
                case "dualSwitched": f["network_type"] = "SA"; f["net_select"] = "Only_5G"
                case "dualNoLTE": f["lte_band_lock"] = nil
                case "dualNoMasks": f["nr5g_nsa_band_lock"] = nil; f["nr5g_sa_band_lock"] = nil
                default: break
                }
            }
            return (try JSONEncoder().encode(f),response.1)
        }
        try await api.login(password:"fixture")
        let info = try await api.info(), status = try await api.status()
        store.useSimulation(api,info:info,snapshot:status)
        let router = store.connected!.id, epoch = store.epoch
        if name.hasPrefix("restart") || name.hasPrefix("reset") {
            await store.discoverAdvanced()
            await store.applyAdvanced(name.hasPrefix("reset") ? .resetBands : .reboot,router:router,confirmedEpoch:epoch)
        } else if name == "dualAfterReauth" || name == "dualStaleReceipt" {
            await api.authorize(reading:Date(),context:status) { true }
            let receipt = try await api.setLTE([3],auto:false)
            await api.authorize(reading:Date(),context:status) { true }
            do { try await api.setNR([78],auto:false,after:name == "dualStaleReceipt" ? receipt : nil) }
            catch RouterError.staleReading {}
        } else {
            let draft = BandDraft(isNR:name.hasPrefix("nr"),lte:BandChoice(values:[3]),nr:BandChoice(values:[78]))
            await store.apply(BandRequest(router:router,draft:draft,both:name.hasPrefix("dual"),epoch:epoch))
        }
        let writes = await wire.writes
        if writes != expected { failures.append(name + "=" + String(describing:writes)) }
        if name == "dualThird" || name == "resetThird" || name == "dualSwitched" {
            let text = name == "resetThird" ? store.advancedResult : store.combinedResult
            if !text.contains("4G") || !text.contains("لم يُرسل أمر 5G") || text.contains("لم تُرسل تعديلات") ||
                store.auditNR != nil || store.auditLTE == nil { failures.append(name + "-partial") }
        }
        await store.disconnect()
    }
    precondition(failures.isEmpty,"B11 binding and second step: \(failures)")
}

// Feed the same events the iOS observer forwards, including a loss and a
// replacement in a single turn. No request leaves the simulated transport.
private actor WiFiFixture {
    let wire = Fixture(12)
    var logins = 0, infos = 0, statuses = 0, writes = 0
    var scenario = ""
    private var onKeys:(@Sendable () async -> Void)?
    func configure(_ name:String, onKeys:(@Sendable () async -> Void)? = nil) {
        scenario = name
        self.onKeys = onKeys
    }
    func respond(_ req:URLRequest) async throws -> (Data,URLResponse) {
        let query = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let cmd = query.first { $0.name == "cmd" }?.value ?? ""
        let isLogin = req.httpMethod == "POST" && String(decoding:req.httpBody ?? Data(),as:UTF8.self).contains("goformId=LOGIN")
        if isLogin { logins += 1 }
        if req.httpMethod == "POST" && !isLogin { writes += 1 }
        if cmd.hasPrefix("wa_inner_version,") { await onKeys?() }
        let (data,response) = try await wire.respond(req)
        if cmd.hasPrefix("hardware_version,") {
            infos += 1
            if scenario == "identity" { return (Data(#"{"model_name":"MC888"}"#.utf8),response) }
        }
        guard cmd.hasPrefix("lte_pci,") else { return (data,response) }
        statuses += 1
        if scenario == "timeout" { throw URLError(.timedOut) }
        var f = try JSONDecoder().decode([String:String].self,from:data)
        if scenario == "denied" { f["loginfo"] = " NO " }
        if scenario == "unknown" { f.removeValue(forKey:"loginfo") }
        f["wan_active_band"] = "B3"; f["nr5g_action_band"] = "n77"
        f["wan_active_channel"] = "1300"; f["nr5g_action_channel"] = "656640"
        f["lte_rsrp"] = "-91"; f["Z5g_rsrp"] = "-99"
        f["lte_band_lock"] = writes > 0 ? "0x4" : "0x5"
        return (try JSONEncoder().encode(f),response)
    }
}
@MainActor func verifyWiFiContinuity() async throws {
    let home = WiFiRoute(index:4,address:0xc0a80002,mask:0xffffff00,gateways:[Data([192,168,0,1])])
    var moved = home, gateway = home, address = home, mask = home
    moved.index = 5
    gateway.gateways = [Data([192,168,0,254])]
    address.address = 0xc0a80102
    mask.mask = 0xffff0000
    let other = moved
    var missingGateway = home
    missingGateway.gateways = []
    precondition(WiFiObservation.usable(missingGateway).compared(to:home) == .pending)
    precondition(WiFiObservation.usable(home).compared(to:home) == .usable(home))
    for name in ["same","metadata","pending","gatewayGap","background","switch","v4","mask","gateway","cellular",
                 "rapid","identity","denied","unknown","timeout","keys","band","afterLoss","pendingSwitch"] {
        let store = RouterStore(), mock = WiFiFixture()
        store.observeWiFi(.usable(home))
        let api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await mock.respond($0) }
        try await api.login(password:"test-password")
        let info = try await api.info(), f = try await api.status()
        store.useSimulation(api,info:info,snapshot:f)
        store.startPolling()
        let id = store.connected!.id, epoch = store.epoch
        let pending = BandRequest(router:id,draft:BandDraft(lte:BandChoice(values:[3])),both:false,epoch:epoch)
        func waitForRead() async throws {
            // A denied loginfo read interrupts trust (epoch moves,
            // fields cleared) without publishing or counting a failed
            // read, and the four-strike session end needs three more
            // 3s polls; return on that first interruption so the
            // manual refresh loop below drives recovery instead of
            // timing out here at 5s.
            let waitEpoch = store.epoch
            for _ in 0..<500 {
                if !store.refreshing && (store.lastUpdate != nil || store.connected == nil || store.failedReads > 0 || store.epoch != waitEpoch) { return }
                try await Task.sleep(for:.milliseconds(10))
            }
            preconditionFailure(name)
        }
        switch name {
        case "same","metadata":
            for _ in 0..<5 { store.observeWiFi(.usable(home)) }
            precondition(store.epoch == epoch && store.polling && store.canApply && store.fields == f)
            store.stopPolling()
            await store.refresh()
            let count = await mock.statuses
            precondition(count == 2 && store.connected?.id == id)
        case "band","keys":
            await mock.configure(name) { await store.observeWiFi(.usable(name == "keys" ? other : home)) }
            await store.apply(pending)
            if name == "band" {
                precondition(store.polling && store.connected?.id == id && store.fields["lte_band_lock"] == "0x4")
            } else { precondition(store.connected == nil && !store.polling) }
        case "switch","v4","mask","gateway","cellular","rapid","pendingSwitch":
            if name == "rapid" || name == "cellular" { store.observeWiFi(.unavailable) }
            if name == "pendingSwitch" { store.observeWiFi(.pending) }
            if name != "cellular" {
                let route = ["v4":address,"mask":mask,"gateway":gateway,"rapid":home][name] ?? moved
                store.observeWiFi(.usable(route))
            }
            await store.apply(pending)
            precondition(store.connected == nil && store.fields.isEmpty && !store.polling && !store.canApply,name)
            precondition(store.bandResult.contains("لم يُرسل الطلب"),name)
        default:
            if name == "background" {
                store.setForeground(false)
                store.observeWiFi(.usable(home))
            } else if name == "gatewayGap" {
                store.observeWiFi(WiFiObservation.usable(missingGateway).compared(to:home))
            } else {
                store.observeWiFi(.pending)
                store.observeWiFi(.pending)
            }
            await store.refresh()
            await store.apply(pending)
            let paused = await mock.statuses
            precondition(paused == 1 && store.fields.isEmpty && !store.canApply && !store.polling && store.epoch != epoch,name)
            await mock.configure(name)
            if name == "afterLoss" { store.observeWiFi(.unavailable) }
            if name == "background" { store.setForeground(true) }
            else { store.observeWiFi(.usable(home)) }
            try await waitForRead()
            if name == "denied" {
                // Four contrary loginfo readings end each session;
                // capped recovery must eventually disconnect.
                for _ in 0..<20 where store.connected != nil { await store.refresh() }
            }
            if ["identity","denied","afterLoss"].contains(name) {
                precondition(store.connected == nil && store.fields.isEmpty && !store.polling,name)
            } else {
                if name == "unknown" {
                    // No loginfo in the status reply is not a denial: the
                    // identity-verified recovery refresh proves the
                    // session, so the app must not stay read-only.
                    precondition(store.canApply && store.polling && store.fields["loginfo"] == nil,name)
                }
                if name == "timeout" {
                    precondition(!store.canApply && store.polling,name)
                    await store.changeBands(nr:false,bands:[3],auto:false)
                    await mock.configure("recovered")
                    await store.refresh()
                }
                let infos = await mock.infos
                let radio = RadioSnapshot(fields:store.fields)
                precondition(infos >= 2 && store.connected?.id == id && store.canApply && store.polling,name)
                precondition(radio.liveLTE && radio.liveNR && radio.lte == "B3" && radio.nr == "n77",name)
            }
            await store.apply(pending)
        }
        let logins = await mock.logins, posts = await mock.writes
        precondition(logins == (name == "denied" ? 4 : 1) && posts == (name == "band" ? 1 : 0),name)
        print("Wi-Fi",name,"manual logins",logins,"POST",posts,"polling",store.polling,"ready",store.canApply)
        await store.disconnect()
    }
}

// One authenticated fixture. Only the denied case may re-login once
// through polling recovery; no command is ever replayed.
private actor RecoveryWire {
    let backend = B11Wire(.service)
    var mode = ""
    var logins = 0, posted = 0, infos = 0
    var during:(@Sendable () async -> Void)?
    func set(_ name:String, during:(@Sendable () async -> Void)? = nil) {
        mode = name; self.during = during
    }
    func respond(_ request:URLRequest) async throws -> (Data,URLResponse) {
        let q = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let cmd = q.first { $0.name == "cmd" }?.value ?? ""
        let isLogin = request.httpMethod == "POST" && String(decoding:request.httpBody ?? Data(),as:UTF8.self).contains("goformId=LOGIN")
        if isLogin { logins += 1 }
        if request.httpMethod == "POST" && !isLogin { posted += 1 }
        if cmd.hasPrefix("apn_mode,") && mode == "admin" { throw URLError(.timedOut) }
        if cmd.hasPrefix("lte_pci,"), mode == "outage" { throw URLError(.networkConnectionLost) }
        if cmd.hasPrefix("hardware_version,") {
            infos += 1
            if mode == "timeout" { throw URLError(.timedOut) }
            if mode == "raceInfo" { await during?() }
        }
        let (data,response) = try await backend.respond(request)
        if request.httpMethod == "POST", mode == "lostReply" { throw URLError(.timedOut) }
        if cmd.hasPrefix("hardware_version,") {
            if mode == "changed" { return (Data(#"{"model_name":"MC888"}"#.utf8),response) }
            if mode == "missingInfo" { return (Data("{}".utf8),response) }
        }
        guard cmd.hasPrefix("lte_pci,") else { return (data,response) }
        if mode == "raceStatus" { await during?() }
        var fields = try JSONDecoder().decode([String:String].self,from:data)
        if ["missing","lostReply","partial"].contains(mode) { fields.removeValue(forKey:"loginfo") }
        if mode == "denied" { fields["loginfo"] = " NO " }
        if mode == "changed" || mode == "raceStatus" {
            fields["wan_active_band"] = "B7"; fields["lte_rsrp"] = "-112"
        }
        return (try JSONEncoder().encode(fields),response)
    }
}

@MainActor func verifyRecoveryBoundary() async throws {
    let route = WiFiRoute(index:4,address:0xc0a80002,mask:0xffffff00,gateways:[])
    let cases = ["normal","single","dual","admin","missingInfo","timeout","changed","denied",
                 "raceInfo","raceStatus","reboot","lostReply","partial","emptyRecheck","partialIdentity"]
    for test in cases {
        let store = RouterStore(), mock = RecoveryWire(), api = try RouterAPI(address:"192.168.0.1")
        store.observeWiFi(.usable(route))
        await api.simulate { try await mock.respond($0) }
        try await api.login(password:"fixture")
        let info = try await api.info(), fields = try await api.status()
        store.useSimulation(api,info:info,snapshot:fields)
        await store.discoverAdvanced()
        let id = store.connected!.id, start = store.epoch
        let draft = BandDraft(lte:BandChoice(values:[3]),nr:BandChoice(values:[78]))
        func submit(_ epoch:Int, dual:Bool = false) async {
            await store.apply(BandRequest(router:id,draft:draft,both:dual,epoch:epoch))
        }
        if test == "emptyRecheck" {
            // A transiently empty identity reply is incomplete, not a
            // different device: the session survives, writes stay
            // blocked until identity is re-read, nothing is posted.
            store.details = [:]
            store.lastUpdate = nil
            await mock.set("missingInfo")
            await store.refresh()
            precondition(store.connected != nil && store.polling &&
                         !store.canApply && !store.targetVerified)
            let attempts = await mock.posted
            precondition(attempts == 0)
            await mock.set("ok")
            await store.refresh()
            precondition(store.targetVerified && store.canApply)
            await store.disconnect()
            continue
        }
        if test == "partialIdentity" {
            // A partial identity reply must not freeze read-only: the next
            // poll asks for info again until the model is confirmed.
            store.details = ["web_version":"partial"]
            precondition(!store.targetVerified)
            await store.refresh()
            precondition(store.targetVerified && store.canApply && store.epoch == start)
            await store.disconnect()
            continue
        }
        if test == "partial" {
            await mock.set("partial")
            await store.refresh()
            precondition(store.canApply && store.epoch == start && store.fields["loginfo"] == nil)
            await store.disconnect()
            continue
        }
        let isRestart = test == "reboot" || test == "lostReply"
        if isRestart {
            await mock.set(test == "reboot" ? "missing" : test)
            await store.applyAdvanced(.reboot,router:id,confirmedEpoch:start)
        } else {
            await mock.set(test == "admin" ? "admin" : "outage")
            switch test {
            case "admin": await store.readAdministration()
            case "single","dual": await submit(start,dual:test == "dual")
            default: await store.refresh()
            }
            precondition(!store.canApply && store.fields.isEmpty && store.epoch != start,test)
            await mock.set(["normal","single","dual","admin"].contains(test) ? "missing" : test) {
                await MainActor.run {
                    if test == "raceInfo" { store.setForeground(false) }
                    if test == "raceStatus" { store.observeWiFi(.unavailable) }
                }
            }
            await store.refresh()
        }
        // Band writes re-read the router after capability discovery and
        // proceed only on an unchanged confirmed band state, so the
        // outage in single/dual blocks the request before any POST.
        // Restart has no such re-read: its POST is attempted once.
        let count = isRestart ? 1 : 0
        if isRestart {
            // The post-restart poll is asynchronous; wait for it to
            // publish instead of racing its identity-verified refresh.
            for _ in 0..<1000 where store.lastUpdate == nil {
                try await Task.sleep(for:.milliseconds(5))
            }
        }
        if test == "denied" {
            for _ in 0..<20 where store.connected != nil { await store.refresh() }
        }
        let before = await mock.posted
        for _ in 0..<1000 where store.refreshing { try await Task.sleep(for:.milliseconds(5)) }
        // Firmware that never reports loginfo in the status reply must
        // still recover: the validating refresh compared the router
        // identity and the status read carried no explicit denial.
        // Only timeout/missingInfo (no identity proof) stay read-only.
        let recovered = ["normal","single","dual","admin","reboot","lostReply"].contains(test)
        precondition(before == count && store.epoch != start,test)
        precondition(store.canApply == recovered && store.canRestart == recovered,test)
        precondition(store.fields["wan_active_band"] != "B7" && store.fields["lte_rsrp"] != "-112",test)
        if ["changed","denied","raceStatus"].contains(test) {
            precondition(store.connected == nil && !store.polling && store.fields.isEmpty,test)
        } else if test == "raceInfo" {
            precondition(!store.polling && store.fields.isEmpty && store.lastUpdate == nil)
        } else {
            if ["timeout","missingInfo"].contains(test) {
                precondition(store.fields.isEmpty && store.lastUpdate == nil && store.polling,test)
            } else {
                precondition(store.lastUpdate != nil && store.readOnlyReason == nil &&
                             store.fields["loginfo"] == nil,test)
            }
            // Requests staged before recovery (start epoch) and during
            // the unverified window must not write after it completes.
            let unverified = recovered ? start : store.epoch
            await submit(unverified)
            await store.applyAdvanced(.reboot,router:id,confirmedEpoch:unverified)
            await mock.set("ok")
            await store.refresh()
            precondition(store.canApply && store.canRestart && store.polling && store.readOnlyReason == nil,test)
            await submit(start)
            await submit(unverified)
            let after = await mock.posted
            precondition(after == count,test)
            // Only a new confirmation following verified recovery may write.
            await store.applyAdvanced(.reboot,router:id,confirmedEpoch:store.epoch)
            let confirmed = await mock.posted
            precondition(confirmed == count+1,test)
        }
        let logins = await mock.logins
        // denied: three contrary readings end each session and capped
        // recovery (three re-logins) eventually disconnects; no other
        // case may log in again.
        precondition(logins == (test == "denied" ? 4 : 1),test)
        await store.disconnect()
    }
    print("RECOVERY",cases.count,"interruption, identity, session, race and fresh confirmation scenarios passed")
}

// Exercise both confirmation handlers with identical post-write telemetry.
// The NR rejection records the attempt but keeps the old NR mask.
@MainActor func verifyResetSessionContinuity() async throws {
    let lte = try RouterProtocol.lteMask([],auto:true)
    let nr = try RouterProtocol.nrMask([],auto:true)
    let reset = ["4G="+lte,"5G="+nr]
    for admin in [false,true] {
        for rejectNR in [false,true] {
            for missing in [false,true] {
                let wire = RestoreWire(omitProof:missing,rejectNR:rejectNR)
                let store = RouterStore(), api = try RouterAPI(address:"192.168.0.1")
                await api.simulate { try await wire.respond($0) }
                try await api.login(password:"test-password")
                let info = try await api.info(), initial = try await api.status()
                store.useSimulation(api,info:info,snapshot:initial)
                await store.discoverAdvanced()
                precondition(store.canApply && initial["loginfo"] == "ok")
                let id = store.connected!.id, start = store.epoch
                if admin {
                    await store.applyAdvanced(.resetBands,router:id,confirmedEpoch:start)
                } else {
                    let auto = BandDraft(lte:.auto,nr:.auto)
                    await store.apply(BandRequest(router:id,draft:auto,both:true,epoch:start))
                }
                // Administration starts its first poll asynchronously, and
                // the poll that carries the post-reset readback can be a
                // full retry delay away. Empty fields alone do not prove
                // that readback arrived: the admin path clears them before
                // returning. In the missing case the readback is proven by
                // the epoch bump from interruptReading().
                for _ in 0..<1000 {
                    if !store.refreshing && ((store.lastUpdate != nil && store.fields["lte_band_lock"] == lte) ||
                                             (missing && store.fields.isEmpty && store.lastUpdate == nil &&
                                              store.epoch != start)) { break }
                    try await Task.sleep(for:.milliseconds(5))
                }
                // A later identity-verified recovery poll may legitimately
                // restore readiness (covered in verifyRecoveryBoundary);
                // stop polling before any await so this checks the
                // readback block itself, not a poll that raced ahead.
                if missing { store.stopPolling() }
                let before = await wire.writes
                // A rejected NR command is not resent in another AD form.
                precondition(before == reset)
                if missing {
                    // A readback without loginfo==ok publishes nothing:
                    // no fields, no fresh timestamp, writes stay blocked
                    // until a later confirmed reading.
                    precondition(store.fields.isEmpty && store.lastUpdate == nil)
                } else {
                    precondition(store.fields["lte_band_lock"] == lte)
                    precondition(store.fields["nr5g_band_mask"] == (rejectNR ? "78" : nr))
                    precondition(store.lastUpdate != nil && store.fields["loginfo"] != nil)
                }
                precondition(!store.refreshing && store.connected?.id == id)
                let ready = store.canApply, changed = store.epoch != start
                let b3 = BandDraft(lte:BandChoice(values:[3]))
                await store.apply(BandRequest(router:id,draft:b3,both:false,epoch:store.epoch))
                let after = await wire.writes
                precondition(after == (missing ? reset : reset + ["4G=0x4"]), "Unexpected B3 authorization after auto reset")
                precondition(ready == !missing && changed == missing)
                if missing { precondition(store.bandResult.contains("لم يُرسل الطلب")) }
                await store.disconnect()
            }
        }
    }
}

// LOGIN result codes from service.js: 4 success, 2 duplicate session,
// 3 wrong password, 5 locked. Automatic re-login must stop at each
// block without another LOGIN POST, and the lock counters are read.
private actor LoginWire {
    var results:[String]
    var logins = 0
    var lockReads = 0
    var lastResult = ""
    init(_ results:[String]) { self.results = results }
    func respond(_ req:URLRequest) throws -> (Data,URLResponse) {
        let url = req.url!
        let query = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems ?? []
        let cmd = query.first { $0.name == "cmd" }?.value ?? ""
        func json(_ fields:[String:String],headers:[String:String] = [:]) throws -> (Data,URLResponse) {
            (try JSONSerialization.data(withJSONObject:fields),
             HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:headers)!)
        }
        if cmd == "LD" { return try json(["LD":"TEST-CHALLENGE"]) }
        if cmd.hasPrefix("psw_fail_num_str") {
            lockReads += 1
            return try json(["psw_fail_num_str":"3","login_lock_time":lastResult == "5" ? "60" : "0"])
        }
        if req.httpMethod == "POST" {
            let body = String(decoding:req.httpBody ?? Data(),as:UTF8.self)
            precondition(body.contains("goformId=LOGIN") && url.query == nil)
            logins += 1
            let result = results.isEmpty ? "4" : results.removeFirst()
            lastResult = result
            return try json(["result":result],headers:["Set-Cookie":"stok=sample; Path=/; HttpOnly"])
        }
        if cmd.hasPrefix("hardware_version,") { return try json(B11.info) }
        return try json(["network_type":"LTE","wan_active_band":"B3","lte_rsrp":"-91","loginfo":"ok"])
    }
}

@MainActor func verifyLoginResultCodes() async throws {
    // Result 4 is success.
    let okWire = LoginWire(["4"]), okAPI = try RouterAPI(address:"192.168.0.1")
    await okAPI.simulate { try await okWire.respond($0) }
    try await okAPI.login(password:"fixture")
    let loginSession = await okAPI.hasSession()
    precondition(loginSession)
    await okAPI.disconnect()
    for (code,name) in [("2","duplicate"),("3","wrong"),("5","locked")] {
        let wire = LoginWire(["4",code]), api = try RouterAPI(address:"192.168.0.1")
        await api.simulate { try await wire.respond($0) }
        try await api.login(password:"fixture")
        _ = try await api.info()
        // Session drops; recovery login answers the blocking code.
        do { try await api.recoverSession(); preconditionFailure(name) }
        catch RouterError.duplicateSession { precondition(name == "duplicate") }
        catch RouterError.wrongPassword { precondition(name == "wrong") }
        catch RouterError.loginLocked { precondition(name == "locked") }
        // A second automatic recovery must not POST LOGIN again.
        do { try await api.recoverSession(); preconditionFailure(name + " retry") }
        catch RouterError.duplicateSession { precondition(name == "duplicate") }
        catch RouterError.wrongPassword { precondition(name == "wrong") }
        catch RouterError.loginLocked { precondition(name == "locked") }
        let logins = await wire.logins, lockReads = await wire.lockReads
        precondition(logins == 2,"\(name) logins=\(logins)")
        precondition(lockReads == (name == "locked" ? 1 : 0),"\(name) lockReads=\(lockReads)")
        await api.disconnect()
    }
    print("LOGIN POST result codes 4/2/3/5 and automatic re-login blocks passed")
}
