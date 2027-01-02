if not __debug__:
    raise SystemExit('verify gates must not run under PYTHONOPTIMIZE/-O: asserts would be stripped')
import sys as _sys_argv
if len(_sys_argv.argv) != 1:
    raise SystemExit('usage: verify_advanced.py (no arguments)')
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
    return _strip_comments((root/'ZTEControl'/name).read_text(encoding='utf-8'))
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
_db = _json.loads((root/'ZTEControl/GameServers.json').read_text(encoding='utf-8'))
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
assert 'GameServers.json' in (root/'ZTEControl.xcodeproj/project.pbxproj').read_text(encoding='utf-8')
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
_all_swift = ''.join(_strip_comments(p.read_text(encoding='utf-8')) for p in (root/'ZTEControl').glob('*.swift'))
assert len(_re_top.findall(r'\bGamingStore\s*(?:\(\s*\)|\.\s*init\s*\()',
                       _all_swift)) == 1, 'gaming store must be shared'
# No section assignment inside any onAppear: landing must keep
# the routed section, whatever value the assignment uses.
for _swift_path in sorted((root/'ZTEControl').glob('*.swift')):
    _code = _strip_comments(_swift_path.read_text(encoding='utf-8'))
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
_checks_gaming = _strip_comments((root/'Tests/AdvancedChecks.swift').read_text(encoding='utf-8'))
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

# --- Hardening: strings cannot satisfy wiring checks ---
# _strip_comments keeps string contents, so a wiring name inside
# a string literal satisfied the checks above. Re-check wiring
# on comment-and-string-stripped code, parse field lists as
# whole sets, and close the alias/brace/dictionary escapes.
def _blank_strings(text):
    """Blank string contents (quotes kept) in comment-stripped
    Swift, so only real code remains."""
    out = []
    i, n = 0, len(text)
    while i < n:
        hashes = 0
        while i + hashes < n and text[i + hashes] == '#':
            hashes += 1
        triple = text.startswith('"""', i + hashes)
        if triple or (i + hashes < n and text[i + hashes] == '"'):
            quote = '"""' if triple else '"'
            terminator = quote + '#' * hashes
            escape = '\\' + '#' * hashes
            j = i + hashes + len(quote)
            while j < n:
                if text.startswith(terminator, j):
                    j += len(terminator)
                    break
                if text.startswith(escape + '(', j):
                    depth = 1
                    j += len(escape) + 1
                    while j < n and depth:
                        if text[j] == '(':
                            depth += 1
                        elif text[j] == ')':
                            depth -= 1
                        j += 1
                    continue
                if text.startswith(escape, j):
                    j += len(escape) + 1
                    continue
                if not triple and text[j] == '\n':
                    break
                j += 1
            out.append('"' + ''.join(
                c if c == '\n' else ' ' for c in text[i:j]) + '"')
            i = j
        else:
            out.append(text[i]); i += 1
    return ''.join(out)
def _code(name):
    return _blank_strings(_swift(name))
_api_code = _code('RouterAPI.swift')
_store_code = _code('Profiles.swift')
_ui_code = _code('ZTEControlApp.swift')
_models_code = _code('AdvancedModels.swift')
for _name in ('TrafficMeter', 'BandAudit', 'NeighborCell',
              'DNSSetting', 'NetworkMode', 'ProbeSummary'):
    assert _re_top.search(r'\b' + _name + r'\b', _models_code), _name
for _name in ('setNetworkMode', 'setDNS', 'setLTECell', 'setNRCell',
              'setBridge', 'reboot', 'connectWAN',
              'discoverCapabilities'):
    assert _re_top.search(r'\bfunc\s+' + _name + r'\s*\(',
                          _api_code), _name
for _name in ('recordTelemetry', 'startScan', 'runProbe'):
    assert _re_top.search(r'\b' + _name + r'\b', _store_code), _name
assert 'AdvancedView(store:store,section:.history)' in _ui_code
assert 'section:.dns' in _ui_code and 'section:.cellLock' in _ui_code
assert 'ICMPEchoPacket' in _code('NetworkProbe.swift')
assert 'IP_BOUND_IF' in _code('NetworkProbe.swift')
assert 'wanTail' in _models_code and 'RouterFieldText' in _models_code
assert 'dnsBadge' in _models_code
# Field lists parsed whole, exactly one declaration each.
_status = _re_top.findall(r'\bstatic let statusFields\s*=\s*"([^"]*)"', api)
assert len(_status) == 1, 'statusFields declared more than once'
_status_fields = _status[0].split(',')
assert len(_status_fields) == len(set(_status_fields)) == 66
assert 'loginfo' in _status_fields
for _key in ('realtime_rx_bytes', 'realtime_tx_bytes', 'ngbr_cell_info',
             'cell_id', 'nr5g_nsa_band_lock', 'lte_pci_lock', 'dns_mode',
             'lte_multi_ca_scell_sig_info'):
    assert _key in _status_fields, _key
_identity = _re_top.findall(r'\bidentityFields\s*=\s*"([^"]*)"', api)
assert len(_identity) == 1
assert _identity[0].split(',') == [
    'hardware_version', 'web_version', 'wa_inner_version', 'cr_version',
    'software_version', 'model_name', 'product_name'], _identity
_keys_match = _re_top.search(r'\bstatic let keys\s*=\s*\[(.*?)\]',
                             _models_text, _re_top.S)
assert _keys_match, 'AdvancedModels keys vanished'
_keys = _re_top.findall(r'"([^"]*)"', _keys_match.group(1))
assert _keys == [
    'apn_mode', 'm_profile_name', 'Current_index', 'wan_apn',
    'ipv6_wan_apn', 'pdp_type', 'pdp_type_roaming', 'ipv6_pdp_type',
    'simcard_roam', 'modem_main_state', 'ConnectionMode',
    'wifi_access_sta_num', 'wifi_chip1_ssid1_ssid',
    'wifi_chip2_ssid1_ssid', 'wifi_chip1_ssid1_max_access_num',
    'wifi_chip2_ssid1_max_access_num',
    'wifi_chip1_ssid1_access_sta_num',
    'wifi_chip2_ssid1_access_sta_num', 'wifi_chip1_ssid1_wifi_coverage'], \
    _keys
_fields_match = _re_top.findall(r'\bstatic let fields\s*=\s*"([^"]*)"',
                                _models_text)
assert len(_fields_match) == 1
assert _fields_match[0].split(',') == [
    'dns_mode', 'prefer_dns_manual', 'standby_dns_manual',
    'ipv6_dns_mode', 'ipv6_prefer_dns_manual',
    'ipv6_standby_dns_manual'], _fields_match
# administration() must not read loginfo: inspect every string
# literal in its body as a field list, not a first-line slice.
_admin = api.split('func administration()', 1)[1].split('func info(', 1)[0]
for _literal in _re_top.findall(r'"([^"]*)"', _admin):
    assert 'loginfo' not in _literal.split(','), _literal
print('PASS: wiring checks on code only, field lists whole')

# --- Hardening: alias, brace-string, Charts dictionary forms ---
_all_code = ''.join(_blank_strings(_strip_comments(p.read_text(encoding='utf-8')))
                    for p in (root/'ZTEControl').glob('*.swift'))
# A typealias for GamingStore would let a second store be built
# under another name, escaping the shared-store count.
assert not _re_top.search(r'\btypealias\s+\w+\s*=\s*GamingStore\b',
                          _all_code), 'typealias for GamingStore'
assert not _re_top.search(r'\btypealias\s+GamingStore\b', _all_code)
# Exactly one instantiation: reference count grows with each view
# observing the shared store, but a second GamingStore() would
# split measurement state.
assert len(_re_top.findall(r'\bGamingStore\s*\(', _all_code)) == 1, \
    len(_re_top.findall(r'\bGamingStore\s*\(', _all_code))
# onAppear brace matching on code only: a "}" string inside the
# closure must not end the scan before a section assignment.
for _swift_path in sorted((root/'ZTEControl').glob('*.swift')):
    _code_text = _blank_strings(_strip_comments(_swift_path.read_text(encoding='utf-8')))
    for _appear in _re_top.finditer(r'\.onAppear\s*\{', _code_text):
        _depth, _index = 0, _appear.end() - 1
        while _index < len(_code_text):
            if _code_text[_index] == '{':
                _depth += 1
            elif _code_text[_index] == '}':
                _depth -= 1
                if _depth == 0:
                    break
            _index += 1
        assert _depth == 0, f'{_swift_path.name}: unbalanced onAppear'
        _body = _code_text[_appear.end():_index]
        assert not _re_top.search(r'(?<![\w])_?section\s*=(?!=)', _body), \
            f'{_swift_path.name}: section assignment in onAppear'
# Charts scales: every dictionary spelling, not only [String: Color].
for _pattern in (r'\[\s*String\s*:\s*Color\s*\]',
                 r'\bDictionary\s*<\s*String\s*,\s*Color\s*>',
                 r'=\s*\[[^\]]*:\s*Color\.',
                 r'\bas\s+\[\s*String\s*:\s*Color\s*\]'):
    assert not _re_top.search(_pattern, _all_code), _pattern
for _scale in _re_top.findall(r'\.chart\w*Scale\(([^)]*)\)', _all_code):
    assert not _re_top.search(r'\[\s*"[^"]*"\s*:', _scale), _scale
# Forbidden raw labels anywhere in the app, not one file.
for _raw in ('"Gaming Ping"', '"Servers"', '"Speedtest"',
             'الوسيط Median', 'Timeout (مهلة', 'Idle خامل',
             'Loaded تحت الحمل', 'dota2', 'Dota'):
    assert _raw not in _all_swift, _raw
print('PASS: no GamingStore alias, onAppear/Charts escapes closed')

# --- Hardening: GameServers.json whitelist and freshness ---
# serverType/combination whitelist per entry, sourceURL pinned
# per id, source pinned by its distinguishing token (Arabic
# label text is edited separately and deliberately not hashed),
# verifiedAt inside a freshness window, and the Swift fallback
# mirror pinned for note/verifiedAt derivation.
import datetime as _datetime
assert set(_db) == {'entries', 'note', 'schemaVersion', 'verifiedAt'}
_expected_entries = {
    'valorant-none': ('valorant', 'none', 'none', False, None, None,
                      None, 'Valorant'),
    'cs2-dxb-relay': ('cs2', 'valveRelay', 'live', True, 'ICMP', None,
                      None,
                      'https://api.steampowered.com/ISteamApps/'
                      'GetSDRConfig/v1/?appid=730'),
    'cs2-fuj-relay': ('cs2', 'valveRelay', 'live', True, 'ICMP', None,
                      None,
                      'https://api.steampowered.com/ISteamApps/'
                      'GetSDRConfig/v1/?appid=730'),
    'pubg-none': ('pubg', 'none', 'none', False, None, None, None,
                  'PUBG'),
    'fortnite-bah': ('fortnite', 'pingHost', 'static', True, 'ICMP',
                     None, 'ping-bah.ds.on.epicgames.com',
                     'https://www.exitlag.com/blog/'
                     'fortnite-middle-east-servers-2026/'),
    'fortnite-mum': ('fortnite', 'pingHost', 'static', True, 'ICMP',
                     None, 'ping-mum.ds.on.epicgames.com',
                     'https://www.exitlag.com/blog/'
                     'fortnite-middle-east-servers-2026/'),
    'fortnite-il': ('fortnite', 'pingHost', 'static', True, 'ICMP',
                    None, 'ping-il.ds.on.epicgames.com',
                    'https://www.exitlag.com/blog/'
                    'fortnite-middle-east-servers-2026/'),
    'apex-me-south-1-beacon': (
        'apex', 'udpBeacon', 'static', True, 'UDP', 7770,
        'gamelift-ping.me-south-1.api.aws',
        'https://docs.aws.amazon.com/gameliftservers/latest/'
        'developerguide/reference-udp-ping-beacons.html'),
    'callofduty-none': ('callOfDuty', 'none', 'none', False, None,
                        None, None, 'Call of Duty'),
    'overwatch2-none': ('overwatch2', 'none', 'none', False, None,
                        None, None, 'Overwatch 2'),
    'siege-uaenorth-beacon': (
        'siege', 'udpBeacon', 'static', True, 'UDP', 3075,
        'mpsqosprod.uaenorth.cloudapp.azure.com',
        'https://learn.microsoft.com/en-us/xbox/playfab/multiplayer/'
        'servers/using-qos-beacons-to-measure-player-latency-to-azure'),
    'league-none': ('leagueOfLegends', 'none', 'none', False, None,
                    None, None, 'League of Legends'),
    'rocket-none': ('rocketLeague', 'none', 'none', False, None, None,
                    None, 'Rocket League'),
}
assert [e['id'] for e in _entries] == list(_expected_entries), \
    [e['id'] for e in _entries]
_source_tokens = {
    'valorant-none': 'Valorant', 'pubg-none': 'PUBG',
    'callofduty-none': 'Call of Duty',
    'overwatch2-none': 'Overwatch 2',
    'league-none': 'League of Legends',
    'rocket-none': 'Rocket League',
    'cs2-dxb-relay': 'GetSDRConfig', 'cs2-fuj-relay': 'GetSDRConfig',
    'fortnite-bah': 'ExitLag', 'fortnite-mum': 'ExitLag',
    'fortnite-il': 'ExitLag', 'apex-me-south-1-beacon': 'GameLift',
    'siege-uaenorth-beacon': 'PlayFab'}
for _e in _entries:
    (_game, _type, _availability, _measurable, _protocol, _port,
     _host, _url) = _expected_entries[_e['id']]
    assert (_e['game'], _e['serverType'], _e['availability'],
            _e['measurable'], _e['protocol'], _e['port'],
            _e['host']) == (_game, _type, _availability, _measurable,
                            _protocol, _port, _host), _e['id']
    if _url.startswith('https://'):
        assert _e['sourceURL'] == _url, (_e['id'], _e['sourceURL'])
    else:
        assert _e['sourceURL'] is None, _e['id']
    assert _source_tokens[_e['id']] in _e['source'], _e['id']
    assert isinstance(_e['region'], str) and _e['region'], _e['id']
    assert _e['city'] is None or isinstance(_e['city'], str), _e['id']
    assert isinstance(_e['note'], str) and _e['note'], _e['id']
_verified = _datetime.date.fromisoformat(_db['verifiedAt'])
_today = _datetime.datetime.now(_datetime.timezone.utc).date()
assert _datetime.date(2027, 1, 1) <= _verified <= _today, _verified
assert (_today - _verified).days <= 180, \
    f'GameServers verifiedAt stale: {_verified} (today {_today})'
for _e in _entries:
    assert _e['verifiedAt'] == _db['verifiedAt'], _e['id']
# Fallback mirror: verifiedAt is the pinned static date equal to
# the JSON date, and note is derived from the mirrored source
# (the full JSON note is not carried by the 12-argument entry()
# helper; pinning the derivation makes any drift fail here).
_static_verified = _re_top.findall(
    r'\bstatic let verifiedAt\s*=\s*"([^"]*)"', _models_gaming)
assert _static_verified == [_db['verifiedAt']], _static_verified
_entry_fn = _models_gaming.split('private static func entry', 1)[1] \
    .split('\n    }\n}', 1)[0]
assert _entry_fn.count('verifiedAt: verifiedAt') == 1, _entry_fn
assert _entry_fn.count('note: source') == 1, _entry_fn
print('PASS: GameServers whitelist, pinned sources, freshness window')
