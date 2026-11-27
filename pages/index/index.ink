<script def>
{
  "navigationBarTitleText": "Switchbot"
}
</script>

<script setup>
// swb-b1 (2026-11-27): SwitchBot status viewer + bedroom AC
// remote for Rokid Glasses. Design: switchbot-laptop/
// AIUI-DESIGN.md (user-approved 2026-11-27).
// The page talks ONLY to the laptop listener
// (POST /switchbot/status, POST /switchbot/ac, talk token in
// the header — same treatment as the talk/radar repos, user
// decision 2026-11-27). The listener holds the SwitchBot
// credentials on the laptop and calls the SwitchBot API;
// this page never sees them.
// Safety by construction (server side): there is NO plug
// command endpoint at all — plugs are read-only here (user
// standing rule 2026-11-26: one plug feeds the NAS, another
// a Tokyo router). The AC device id is fixed in the listener;
// every send is a full setAll state, never a toggle.
// The AC state shown is the last state SENT by this system
// (the listener's record), labelled 送信記録: IR is one-way
// and the AC's real state cannot be read back.
// Screens: status (hub temp/humidity, AC sent record, all 6
// plugs read-only, menu) -> ac (power on/off send at once,
// mode ->, temp ->) -> mode select / temp adjust. Mode and
// temp sends go out with power ON even when the record says
// OFF (user decision 2026-11-27).
// Gestures (zaisen/radar/odekake lineage): swipe up/down =
// move selection (temp screen: -/+1 deg), tap = execute,
// BACK = one level back (top screen: refresh); BACK within
// 3 s of a swipe or of the previous BACK is NOT consumed and
// passes through to the OS exit (zai-b40/rdr-b12 rule).
// Tap detection is the odk-b7 form: GlobalHook keyUp arms a
// 500 ms timer that fires the tap, Enter keyUp confirms at
// once, and any arrow keyDown/keyUp cancels the arm (a long
// swipe's late ArrowDown keyUp used to fire a spurious tap).
const MODES = ['heat', 'cool', 'dry', 'fan', 'auto'];
const MODE_LABEL = { heat: '暖房', cool: '冷房', dry: '除湿', fan: '送風', auto: '自動' };
function hhmm(ms) {
  const d = new Date(ms);
  return ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2);
}
function fmtNum(n) { return String(Math.round(n * 10) / 10); }
function fmtW(w) { return String(Math.round(w * 10) / 10) + 'W'; }

export default {
  data: {
    build: 'swb-b1',
    head: 'SwitchBot',
    footLine: '',
    L0: '', L1: '', L2: '', L3: '', L4: '', L5: '', L6: '', L7: '',
    L8: '', L9: '', L10: '', L11: '', L12: '', L13: '',
    L0c: 'line', L1c: 'line', L2c: 'line', L3c: 'line',
    L4c: 'line', L5c: 'line', L6c: 'line', L7c: 'line',
    L8c: 'line', L9c: 'line', L10c: 'line', L11c: 'line',
    L12c: 'line', L13c: 'line'
  },
  _base: 'http://100.124.235.107:18765/switchbot/',
  _token: 'gchat-4c1d9a72',
  _screen: 'status',
  _sel: 0,
  _modeSel: 0,
  _tempEdit: 26,
  _hub: null,
  _plugs: null,
  _ac: null,
  _fetchedAt: 0,
  _fresh: false,
  _msg: '',
  _sending: false,
  _tapTimer: null,
  _tapLockUntil: 0,
  _lastBackAt: 0,
  _lastInteractAt: 0,
  _pollTimer: null,
  _pollLeft: 0,
  pollMs: 3000,
  onLoad() {
    this._pollLeft = 20;
    this.render();
    this.fetchStatus();
  },
  curMode() { return this._ac ? this._ac.mode : 'heat'; },
  curTemp() { return this._ac ? this._ac.temp : 26; },
  acText() {
    if (!this._ac) return '不明';
    return MODE_LABEL[this._ac.mode] + ' ' + this._ac.temp + '℃ '
      + (this._ac.power === 'on' ? 'ON' : 'OFF') + ' (' + hhmm(this._ac.at) + ')';
  },
  menuLine(label, idx) {
    return (this._sel === idx ? '▶ ' : '　') + label;
  },
  render() {
    let head = 'SwitchBot';
    let foot = this.data.build;
    const lines = [];
    if (this._screen === 'status') {
      lines.push(this._hub
        ? '室温 ' + fmtNum(this._hub.temp) + '℃ 湿度 ' + fmtNum(this._hub.hum) + '%'
        : '室温 取得中…');
      lines.push('AC 送信記録: ' + this.acText());
      lines.push('プラグ電力（読専）');
      if (this._plugs) {
        for (let i = 0; i < this._plugs.length; i++) {
          const p = this._plugs[i];
          lines.push(p.ok
            ? p.name + ' ' + fmtW(p.w) + (p.power === 'off' ? ' (OFF)' : '')
            : p.name + ' —');
        }
      } else {
        lines.push('取得中…');
      }
      lines.push('');
      if (this._msg) lines.push(this._msg);
      lines.push(this.menuLine('エアコン操作', 0));
      lines.push(this.menuLine('状態を更新', 1));
      foot += this._fetchedAt
        ? ' ' + hhmm(this._fetchedAt) + '取得 スワイプ:選択 タップ:実行'
        : ' スワイプ:選択 タップ:実行';
    } else if (this._screen === 'ac') {
      head = 'エアコン操作';
      lines.push('送信記録: ' + this.acText());
      lines.push(this.menuLine('電源ON', 0));
      lines.push(this.menuLine('電源OFF', 1));
      lines.push(this.menuLine('モード切替 →', 2));
      lines.push(this.menuLine('温度設定 →', 3));
      if (this._msg) lines.push(this._msg);
      foot += ' タップ:送信/移動 BACK:戻る';
    } else if (this._screen === 'mode') {
      head = 'モード切替';
      lines.push('現在: ' + (this._ac ? MODE_LABEL[this._ac.mode] : '不明'));
      for (let i = 0; i < MODES.length; i++) {
        lines.push((this._modeSel === i ? '▶ ' : '　') + MODE_LABEL[MODES[i]]);
      }
      if (this._msg) lines.push(this._msg);
      foot += ' タップ:送信(電源ON) BACK:戻る';
    } else {
      head = '温度設定';
      lines.push('');
      lines.push('　' + this._tempEdit + '℃');
      lines.push('スワイプ: 上下で変更');
      if (this._msg) lines.push(this._msg);
      foot += ' タップ:送信(電源ON) BACK:やめる';
    }
    const patch = { head: head, footLine: foot };
    for (let k = 0; k < 14; k++) {
      patch['L' + k] = lines[k] || '';
      patch['L' + k + 'c'] = patch['L' + k] ? 'line' : 'line gone';
    }
    if (this._screen === 'temp') patch.L1c = 'big';
    this.setData(patch);
  },
  refresh() {
    this._pollLeft = 20;
    this.fetchStatus();
  },
  fetchStatus() {
    try {
      wx.request({
        url: this._base + 'status',
        method: 'POST',
        header: { 'X-Talk-Token': this._token, 'content-type': 'application/json' },
        data: {},
        success: (res) => {
          const d = (res && res.data) || {};
          if (d && d.ok) {
            if (d.hub) this._hub = d.hub;
            if (Array.isArray(d.plugs)) this._plugs = d.plugs;
            if (d.ac) this._ac = d.ac;
            if (typeof d.fetchedAt === 'number' && d.fetchedAt > 0) this._fetchedAt = d.fetchedAt;
            this._fresh = !!d.fresh;
          }
          this.render();
          this.maybePoll();
        },
        fail: () => { this.maybePoll(); }
      });
    } catch (e) { this.maybePoll(); }
  },
  // The listener sweeps in the background when its cache is
  // stale and answers at once with the old snapshot
  // (fresh:false, or plugs:null on a cold server). Re-ask
  // every pollMs until a fresh snapshot lands (max ~20).
  maybePoll() {
    if ((this._plugs && this._fresh) || this._pollLeft <= 0) return;
    this._pollLeft--;
    if (this._pollTimer) clearTimeout(this._pollTimer);
    this._pollTimer = setTimeout(() => { this._pollTimer = null; this.fetchStatus(); }, this.pollMs);
  },
  sendAc(power, mode, temp, after) {
    if (this._sending) return;
    this._sending = true;
    this._msg = '送信中…';
    this.render();
    try {
      wx.request({
        url: this._base + 'ac',
        method: 'POST',
        header: { 'X-Talk-Token': this._token, 'content-type': 'application/json' },
        data: { power: power, mode: mode, temp: temp },
        success: (res) => {
          this._sending = false;
          const d = (res && res.data) || {};
          if (res && res.statusCode === 200 && d.ac) {
            this._ac = d.ac;
            this._msg = '送信しました';
            if (after) after();
          } else {
            this._msg = '送信失敗';
          }
          this.render();
        },
        fail: () => { this._sending = false; this._msg = '送信失敗'; this.render(); }
      });
    } catch (e) {
      this._sending = false;
      this._msg = '送信失敗';
      this.render();
    }
  },
  fireTap() {
    this._tapLockUntil = Date.now() + 700;
    this._lastInteractAt = Date.now();
    if (this._sending) return;
    if (this._screen === 'status') {
      if (this._sel === 0) {
        this._screen = 'ac';
        this._sel = 0;
        this._msg = '';
      } else {
        this._msg = '';
        this.refresh();
      }
    } else if (this._screen === 'ac') {
      if (this._sel === 0) {
        this.sendAc('on', this.curMode(), this.curTemp(), null);
      } else if (this._sel === 1) {
        this.sendAc('off', this.curMode(), this.curTemp(), null);
      } else if (this._sel === 2) {
        this._screen = 'mode';
        this._modeSel = MODES.indexOf(this.curMode());
        if (this._modeSel < 0) this._modeSel = 0;
        this._msg = '';
      } else {
        this._screen = 'temp';
        this._tempEdit = this.curTemp();
        this._msg = '';
      }
    } else if (this._screen === 'mode') {
      const mode = MODES[this._modeSel];
      const temp = this.curTemp();
      this.sendAc('on', mode, temp, () => { this._screen = 'ac'; this._sel = 0; });
    } else {
      const mode = this.curMode();
      const temp = this._tempEdit;
      this.sendAc('on', mode, temp, () => { this._screen = 'ac'; this._sel = 0; });
    }
    this.render();
  },
  doSwipe(down) {
    this._lastInteractAt = Date.now();
    if (this._screen === 'temp') {
      this._tempEdit += down ? -1 : 1;
      if (this._tempEdit < 16) this._tempEdit = 16;
      if (this._tempEdit > 30) this._tempEdit = 30;
    } else if (this._screen === 'mode') {
      const n = MODES.length;
      this._modeSel = (this._modeSel + (down ? 1 : -1) + n) % n;
    } else {
      const n = this._screen === 'ac' ? 4 : 2;
      this._sel = (this._sel + (down ? 1 : -1) + n) % n;
    }
    this.render();
  },
  goBack() {
    if (this._screen === 'mode' || this._screen === 'temp') {
      this._screen = 'ac';
      this._sel = 0;
      this._msg = '';
      this.render();
      return;
    }
    if (this._screen === 'ac') {
      this._screen = 'status';
      this._sel = 0;
      this._msg = '';
      this.render();
      this.refresh();
      return;
    }
    this.refresh();
  },
  clearTapArm() {
    if (this._tapTimer) { clearTimeout(this._tapTimer); this._tapTimer = null; }
  },
  onKeyDown(event) {
    const code = event && event.code;
    if (code === 'ArrowUp' || code === 'ArrowDown'
        || code === 'ArrowLeft' || code === 'ArrowRight') {
      this.clearTapArm();
    }
  },
  onKeyUp(event) {
    const code = event && event.code;
    const kc = event && (typeof event.keyCode === 'number' ? event.keyCode
      : (typeof event.which === 'number' ? event.which : -1));
    // BACK: first press goes back one screen (top screen:
    // refresh). A press within 3 s of the previous BACK or
    // of the last tap/swipe is NOT consumed, so the OS exit
    // sequence proceeds (zai-b40/rdr-b12 rule).
    if (code === 'Backspace' || code === 'Escape' || code === 'BrowserBack'
        || code === 'Back' || code === 'GoBack' || kc === 4 || kc === 27) {
      if (Date.now() - this._lastBackAt < 3000
          || Date.now() - this._lastInteractAt < 3000) return;
      event.preventDefault();
      this._lastBackAt = Date.now();
      this.goBack();
      return;
    }
    if (code === 'GlobalHook') {
      event.preventDefault();
      if (Date.now() < this._tapLockUntil) return;
      if (this._tapTimer) return;
      this._tapTimer = setTimeout(() => { this._tapTimer = null; this.fireTap(); }, 500);
      return;
    }
    if (code === 'Enter') {
      event.preventDefault();
      if (Date.now() < this._tapLockUntil) return;
      this.clearTapArm();
      this.fireTap();
      return;
    }
    if (code === 'ArrowLeft' || code === 'ArrowRight') {
      // Horizontal components of a physical swipe: not page
      // actions, but they prove a swipe — cancel the tap arm.
      this.clearTapArm();
      return;
    }
    if (code === 'ArrowUp' || code === 'ArrowDown') {
      event.preventDefault();
      this.clearTapArm();
      this.doSwipe(code === 'ArrowDown');
    }
  }
}
</script>

<page>
  <view class="container">
    <text class="head">{{ head }}</text>
    <text class="{{ L0c }}">{{ L0 }}</text>
    <text class="{{ L1c }}">{{ L1 }}</text>
    <text class="{{ L2c }}">{{ L2 }}</text>
    <text class="{{ L3c }}">{{ L3 }}</text>
    <text class="{{ L4c }}">{{ L4 }}</text>
    <text class="{{ L5c }}">{{ L5 }}</text>
    <text class="{{ L6c }}">{{ L6 }}</text>
    <text class="{{ L7c }}">{{ L7 }}</text>
    <text class="{{ L8c }}">{{ L8 }}</text>
    <text class="{{ L9c }}">{{ L9 }}</text>
    <text class="{{ L10c }}">{{ L10 }}</text>
    <text class="{{ L11c }}">{{ L11 }}</text>
    <text class="{{ L12c }}">{{ L12 }}</text>
    <text class="{{ L13c }}">{{ L13 }}</text>
    <text class="foot">{{ footLine }}</text>
  </view>
</page>

<style>
.container {
  display: flex;
  flex-direction: column;
  align-items: flex-start;
  justify-content: flex-start;
  height: 100vh;
  padding: 6px;
}

.head {
  color: #40FF5E;
  font-size: 17px;
  line-height: 19px;
  margin-bottom: 3px;
}

.line {
  color: #40FF5E;
  font-size: 19px;
  line-height: 20px;
}

.big {
  color: #40FF5E;
  font-size: 32px;
  line-height: 34px;
}

.foot {
  color: #40FF5E99;
  font-size: 15px;
  line-height: 17px;
  margin-top: 3px;
}

.gone {
  line-height: 0px;
  font-size: 0px;
  height: 0px;
  margin-top: 0px;
}
</style>
