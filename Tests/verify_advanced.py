from pathlib import Path
import re as _re_top
root=Path(__file__).resolve().parents[1]
def _strip_comments(text):
    """Blank Swift comments, keeping strings: wiring mentioned
    only in a comment must not satisfy a wire check."""
    out=[]; i=0; n=len(text)
    while i<n:
        if text.startswith('//',i):
            end=text.find('\n',i); end=n if end<0 else end
            out.append(' '*(end-i)); i=end
        elif text.startswith('/*',i):
            depth=0; j=i
            while j<n:
                if text.startswith('/*',j): depth+=1; j+=2
                elif text.startswith('*/',j):
                    depth-=1; j+=2
                    if depth==0: break
                else: j+=1
            out.append(''.join(c if c=='\n' else ' ' for c in text[i:j])); i=j
        elif text[i]=='"':
            hashes=0
            while i-hashes-1>=0 and text[i-hashes-1]=='#': hashes+=1
            triple=text.startswith('"""',i)
            quote='"""' if triple else '"'
            terminator=quote+'#'*hashes
            escape='\\'+'#'*hashes
            j=i+len(quote)
            while j<n:
                if text.startswith(terminator,j):
                    j+=len(terminator); break
                if text.startswith(escape+'(',j):
                    depth=1; j+=len(escape)+1
                    while j<n and depth:
                        if text[j]=='(': depth+=1
                        elif text[j]==')': depth-=1
                        j+=1
                    continue
                if text.startswith(escape,j):
                    j+=len(escape)+1; continue
                if not triple and text[j]=='\n': break
                j+=1
            out.append(text[i:j]); i=j
        else:
            out.append(text[i]); i+=1
    return ''.join(out)
def _swift(name):
    return _strip_comments((root/'ZTEControl'/name).read_text())
api=_swift('RouterAPI.swift')
store=_swift('Profiles.swift')
ui=_swift('ZTEControlApp.swift')
for key in ('realtime_rx_bytes','realtime_tx_bytes','ngbr_cell_info','cell_id','nr5g_nsa_band_lock','lte_pci_lock','dns_mode','lte_multi_ca_scell_sig_info'):
    assert key in api.split('static let statusFields',1)[1].split('\n',1)[0], f'missing telemetry: {key}'
for name in ('TrafficMeter','BandAudit','NeighborCell','DNSSetting','NetworkMode','ProbeSummary'):
    assert name in _swift('AdvancedModels.swift'), name
for name in ('setNetworkMode','setDNS','setLTECell','setNRCell','setBridge','reboot','connectWAN','discoverCapabilities'):
    assert 'func '+name in api, name
assert 'recordTelemetry' in store and 'startScan' in store and 'runProbe' in store
assert 'AdvancedView(store:store,section:.history)' in ui and 'section:.dns' in ui and 'section:.cellLock' in ui
assert (root/'Tests/AdvancedChecks.swift').is_file()
# loginfo is requested in polling only, where its value is "ok" for a
# live session and contrary readings get the three-strike counter.
assert 'loginfo' in api.split('static let statusFields',1)[1].split('\n',1)[0]
assert 'loginfo' not in api.split('static let identityFields',1)[1].split('\n',1)[0]
_models=_swift('AdvancedModels.swift')
assert 'loginfo' not in _models.split('static let keys = [',1)[1].split(']',1)[0]
assert 'loginfo' not in _models.split('static let fields =',1)[1].split('\n',1)[0]
assert 'loginfo' not in api.split('func administration()',1)[1].split('func info(',1)[0].split('read(',1)[1]
probe=_swift('NetworkProbe.swift')
assert 'ICMPEchoPacket' in probe and 'IP_BOUND_IF' in probe, 'Missing interface-restricted ICMP echo'
# WAN real wrapper, DNS IPv4 preservation and honest badges stay wired.
_models_text=_swift('AdvancedModels.swift')
assert 'wanTail' in _models_text and 'ppp_connected' in _models_text and 'ppp_disconnected' in _models_text
assert 'توقيع أخرى' not in _models_text
assert 'RouterFieldText' in _models_text and 'dnsBadge' in _models_text
assert 'wan-evidence' in _swift('AdvancedView.swift')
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
_models_gaming = _swift('GamingModels.swift')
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
_app = _swift('ZTEControlApp.swift')
_views = _swift('GamingViews.swift')
_engine = _swift('GamingEngine.swift')
_radio = _swift('RadioViews.swift')
_advanced = _swift('AdvancedView.swift')
_all_swift = ''.join(_strip_comments(p.read_text()) for p in (root/'ZTEControl').glob('*.swift'))
assert len(_re_top.findall(r'\bGamingStore\s*(?:\(\s*\)|\.\s*init\s*\()',
                       _all_swift)) == 1, 'gaming store must be shared'
# No section assignment inside any onAppear: landing must keep
# the routed section, whatever value the assignment uses.
for _swift_path in sorted((root/'ZTEControl').glob('*.swift')):
    _code = _strip_comments(_swift_path.read_text())
    for _appear in _re_top.finditer(r'\.onAppear\s*\{', _code):
        _depth, _index = 0, _appear.end() - 1
        while _index < len(_code):
            if _code[_index] == '{':
                _depth += 1
            elif _code[_index] == '}':
                _depth -= 1
                if _depth == 0:
                    break
            _index += 1
        _body = _code[_appear.end():_index]
        assert not _re_top.search(r'(?<![\w])_?section\s*=(?!=)', _body), \
            f'{_swift_path.name}: section assignment in onAppear'
assert 'initialSection:.speed' in _radio and 'initialSection:.speed' in _app
assert 'initialSection:.ping' in _app
assert not _re_top.search(r'\bsection\s*=\s*initialSection\b', _views)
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

# Gaming review fixes (build #48): semantic database validation,
# honest source naming, no stored relay addresses, method-correct
# endpoints, discovery budget/partial, speed methodology, guards.
import re as _re
_ids = [e['id'] for e in _entries]
assert len(set(_ids)) == len(_ids), 'duplicate GameServers ids'
for _e in _entries:
    assert _e['region'] and _e['source']
    assert _e['sourceURL'] is None or _e['sourceURL'].startswith('https://'), _e['id']
    if _e['serverType'] == 'pingHost':
        assert _e['protocol'] == 'ICMP' and _e['port'] is None, _e['id']
    if _e['serverType'] == 'udpBeacon':
        assert _e['protocol'] == 'UDP' and isinstance(_e['port'], int), _e['id']
        assert 'لا يثبت' in _e['note'], _e['id']
    if _e['host']:
        assert _re.fullmatch(r'[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+', _e['host']), _e['id']
        assert not _re.fullmatch(r'\d+\.\d+\.\d+\.\d+', _e['host']), _e['id']
assert 'رسمية من Epic' not in _json.dumps(_db, ensure_ascii=False)
assert 'رسمية من Epic' not in _models_gaming
assert 'مصدر ثالث' in _models_gaming
# Fallback table mirrors JSON ids, games, hosts and source URLs.
_expected_ports = {
    'valorant-none': None, 'cs2-dxb-relay': None, 'cs2-fuj-relay': None,
    'pubg-none': None, 'fortnite-bah': None, 'fortnite-mum': None,
    'fortnite-il': None, 'apex-me-south-1-beacon': 7770,
    'callofduty-none': None, 'overwatch2-none': None,
    'siege-uaenorth-beacon': 3075, 'league-none': None,
    'rocket-none': None}
assert {e['id']: e['port'] for e in _entries} == _expected_ports, \
    {e['id']: e['port'] for e in _entries}
# Full fallback mirror: every positional entry(...) argument
# (id, game, region, city, host, port, protocol, source,
# sourceURL, serverType, measurable, availability) must match
# the JSON entry, not only id+game.
def _split_top_level(text):
    parts, depth, start, index = [], 0, 0, 0
    while index < len(text):
        char = text[index]
        if char == '"':
            index += 1
            while index < len(text) and text[index] != '"':
                index += 2 if text[index] == '\\' else 1
        elif char in '([{':
            depth += 1
        elif char in ')]}':
            depth -= 1
        elif char == ',' and depth == 0:
            parts.append(text[start:index]); start = index + 1
        index += 1
    parts.append(text[start:])
    return [part.strip() for part in parts]
def _swift_value(token):
    if token == 'nil':
        return None
    if token in ('true', 'false'):
        return token == 'true'
    if token.startswith('.'):
        return token[1:]
    if token.startswith('"'):
        return _json.loads(token)
    return int(token)
_fallback_block = _models_gaming.split('static let fallbackEntries',1)[1] \
    .split('private static func entry',1)[0]
_fallback_rows = []
for _call in _re.finditer(r'\bentry\s*\(', _fallback_block):
    _depth, _index = 0, _call.end() - 1
    while _index < len(_fallback_block):
        char = _fallback_block[_index]
        if char == '"':
            _index += 1
            while _index < len(_fallback_block) and _fallback_block[_index] != '"':
                _index += 2 if _fallback_block[_index] == '\\' else 1
        elif char == '(':
            _depth += 1
        elif char == ')':
            _depth -= 1
            if _depth == 0:
                break
        _index += 1
    _args = [_swift_value(a) for a in
             _split_top_level(_fallback_block[_call.end():_index])]
    assert len(_args) == 12, _args
    _fallback_rows.append(dict(zip(
        ('id','game','region','city','host','port','protocol',
         'source','sourceURL','serverType','measurable','availability'),
        _args)))
assert len(_fallback_rows) == len(_entries), len(_fallback_rows)
_by_id = {e['id']: e for e in _entries}
for _row in _fallback_rows:
    _json_entry = _by_id[_row['id']]
    for _field, _value in _row.items():
        assert _json_entry[_field] == _value, \
            (_row['id'], _field, _value, _json_entry[_field])
_fallback = [(row['id'], row['game']) for row in _fallback_rows]
assert sorted(_fallback) == sorted((e['id'], e['game']) for e in _entries), _fallback
for _e in _entries:
    if _e['sourceURL']:
        assert _e['sourceURL'] in _models_gaming, _e['id']
    assert f'"{_e["serverType"]}"' in _models_gaming, _e['id']
assert 'isValidDatabase' in _models_gaming and 'isValidEntry' in _models_gaming
assert 'endpointDescription' in _models_gaming
assert 'responseCode' in _models_gaming
assert 'GamingDiscoveryPlan' in _models_gaming
assert 'reportedMbps' in _models_gaming and 'loadedSamples' in _models_gaming
_measurements = _swift('Measurements.swift')
assert 'العنوان لا يُخزَّن' in _measurements and 'scrubbed' in _measurements
_probe = _swift('NetworkProbe.swift')
assert 'resolveTimed(host, token: token)' in _probe
assert 'isUnreachable' in _probe
assert 'discoveryPartial' in _engine and 'relays[.cs2] = nil' in _engine
assert 'router.ready' in _engine.split('func fetchRelays', 1)[1].split('func ', 1)[0]
assert 'captureContext' in _engine and 'contextWatch' in _engine
assert 'saveGame' in store and '-> Bool' in store
assert 'gaming.lastGame' in store
assert 'discoveryPartial' in _views
assert 'fetchRelaysIfNeeded' in _views and 'fetchCS2IfNeeded' in _views
_checks_gaming = _strip_comments((root/'Tests/AdvancedChecks.swift').read_text())
assert 'ليس خدمة Speedtest.net' in _checks_gaming
assert 'GamingStore()' in _checks_gaming
assert 'sampleTCP(host: "192.168.0.1"' in _checks_gaming
print('PASS: gaming review fixes, semantic database gate, honest sources')

# Build #53: Charts scales take KeyValuePairs, never a Dictionary.
# A typed [String: Color] cannot convert; guard every scale call.
for _scale in _re.findall(r'\.chart\w*Scale\(([^)]*)\)', _all_swift):
    assert ': Color]' not in _scale and 'Dictionary' not in _scale, _scale
assert '[String: Color]' not in _all_swift, 'dictionary color scale (build 53)'
# An inferred dictionary literal assigned then passed to a scale
# evades the typed check above; forbid Color-valued literals too.
assert not _re.search(r'=\s*\[[^\]]*:\s*Color\.', _all_swift), 'inferred color dictionary (build 53)'
assert 'KeyValuePairs<String, Color>' in _views
print('PASS: charts scales use KeyValuePairs, not dictionaries')
