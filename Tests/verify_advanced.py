from pathlib import Path
root=Path(__file__).resolve().parents[1]
api=(root/'ZTEControl/RouterAPI.swift').read_text()
store=(root/'ZTEControl/Profiles.swift').read_text()
ui=(root/'ZTEControl/ZTEControlApp.swift').read_text()
for key in ('realtime_rx_bytes','realtime_tx_bytes','ngbr_cell_info','cell_id','nr5g_nsa_band_lock','lte_pci_lock','dns_mode','lte_multi_ca_scell_sig_info'):
    assert key in api.split('static let statusFields',1)[1].split('\n',1)[0], f'missing telemetry: {key}'
for name in ('TrafficMeter','BandAudit','NeighborCell','DNSSetting','NetworkMode','ProbeSummary'):
    assert name in (root/'ZTEControl/AdvancedModels.swift').read_text(), name
for name in ('setNetworkMode','setDNS','setLTECell','setNRCell','setBridge','reboot','connectWAN','discoverCapabilities'):
    assert 'func '+name in api, name
assert 'recordTelemetry' in store and 'startScan' in store and 'runProbe' in store
assert 'AdvancedView(store:store,section:.history)' in ui and 'section:.dns' in ui and 'section:.cellLock' in ui
assert (root/'Tests/AdvancedChecks.swift').is_file()
# loginfo is requested in polling only, where its value is "ok" for a
# live session and contrary readings get the three-strike counter.
assert 'loginfo' in api.split('static let statusFields',1)[1].split('\n',1)[0]
assert 'loginfo' not in api.split('static let identityFields',1)[1].split('\n',1)[0]
_models=(root/'ZTEControl/AdvancedModels.swift').read_text()
assert 'loginfo' not in _models.split('static let keys = [',1)[1].split(']',1)[0]
assert 'loginfo' not in _models.split('static let fields =',1)[1].split('\n',1)[0]
assert 'loginfo' not in api.split('func administration()',1)[1].split('func info(',1)[0].split('read(',1)[1]
probe=(root/'ZTEControl/NetworkProbe.swift').read_text()
assert 'ICMPEchoPacket' in probe and 'IP_BOUND_IF' in probe, 'Missing interface-restricted ICMP echo'
# WAN real wrapper, DNS IPv4 preservation and honest badges stay wired.
_models_text=(root/'ZTEControl/AdvancedModels.swift').read_text()
assert 'wanTail' in _models_text and 'ppp_connected' in _models_text and 'ppp_disconnected' in _models_text
assert 'توقيع أخرى' not in _models_text
assert 'RouterFieldText' in _models_text and 'dnsBadge' in _models_text
assert 'wan-evidence' in (root/'ZTEControl/AdvancedView.swift').read_text()
print('PASS: advanced telemetry, commands, models and UI wiring')

# Gaming destination database: documented JSON, mirrored in the
# Swift fallback table, registered as an app resource. No guessed
# hosts, no Ookla/Netflix servers, no Dota 2 in the ten-game list.
import json as _json
_db = _json.loads((root/'ZTEControl/GameServers.json').read_text())
assert _db['schemaVersion'] == 1 and _db['verifiedAt'] == '2027-01-01'
_entries = _db['entries']
assert len(_entries) == 13, len(_entries)
_games = ['valorant','cs2','pubg','fortnite','apex','callOfDuty',
          'overwatch2','siege','leagueOfLegends','rocketLeague']
assert sorted({e['game'] for e in _entries}) == sorted(_games)
_required = {'id','game','region','city','host','port','protocol','source',
             'sourceURL','verifiedAt','serverType','measurable','availability','note'}
for _e in _entries:
    assert set(_e) == _required, _e['id']
    assert _e['verifiedAt'] == '2027-01-01' and _e['source'] and _e['note']
    if _e['availability'] == 'static':
        assert _e['measurable'] and _e['host'] and _e['protocol'] in ('ICMP','UDP')
    elif _e['availability'] == 'live':
        assert _e['measurable'] and _e['host'] is None and _e['game'] == 'cs2'
    else:
        assert _e['availability'] == 'none' and not _e['measurable'] and _e['host'] is None
_hosts = {e['host'] for e in _entries if e['host']}
assert _hosts == {'ping-bah.ds.on.epicgames.com','ping-mum.ds.on.epicgames.com',
                  'ping-il.ds.on.epicgames.com','gamelift-ping.me-south-1.api.aws',
                  'mpsqosprod.uaenorth.cloudapp.azure.com'}, _hosts
_models_gaming = (root/'ZTEControl/GamingModels.swift').read_text()
for _e in _entries:
    assert f'"{_e["id"]}"' in _models_gaming, _e['id']
    if _e['host']:
        assert _e['host'] in _models_gaming, _e['host']
assert 'dota2' not in _models_gaming and 'Dota' not in _models_gaming
assert 'GameServers.json' in (root/'ZTEControl.xcodeproj/project.pbxproj').read_text()
assert 'forResource: "GameServers"' in _models_gaming
for _bad in ('speedtest.net', 'fast.com', 'netflix'):
    assert _bad not in _json.dumps(_db).lower(), _bad
print('PASS: documented game-server database, mirrored catalog, resource registration')

# Gaming design-review regressions stay fixed: one shared store,
# speed entry opens the speed section, no section reset on appear,
# no embedded second center in advanced controls, CS2 never mixes
# a region estimate with relays, best badge needs a finished scan.
_app = (root/'ZTEControl/ZTEControlApp.swift').read_text()
_views = (root/'ZTEControl/GamingViews.swift').read_text()
_engine = (root/'ZTEControl/GamingEngine.swift').read_text()
_radio = (root/'ZTEControl/RadioViews.swift').read_text()
_advanced = (root/'ZTEControl/AdvancedView.swift').read_text()
_all_swift = ''.join(p.read_text() for p in (root/'ZTEControl').glob('*.swift'))
assert _all_swift.count('GamingStore()') == 1, 'gaming store must be shared'
assert 'initialSection:.speed' in _radio and 'initialSection:.speed' in _app
assert 'initialSection:.ping' in _app
assert 'section = initialSection' not in _views
assert 'GamingHubView(store:store)' not in _advanced
assert 'advanced-gaming-link' in _advanced
assert 'if game == .cs2 { return [] }' in _models_gaming
assert 'bestID' in _models_gaming and 'discoveryCompleted' in _engine
assert 'GamingChartSegments' in _models_gaming
assert 'messageKind' in _engine and 'resultOrigin' in _engine
for _raw in ('"Gaming Ping"', '"Servers"', '"Speedtest"', 'الوسيط Median',
             'Timeout (مهلة', 'Idle خامل', 'Loaded تحت الحمل'):
    assert _raw not in _views, _raw
print('PASS: gaming shared store, section routing, scoped results, honest badges')
