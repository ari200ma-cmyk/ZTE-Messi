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
