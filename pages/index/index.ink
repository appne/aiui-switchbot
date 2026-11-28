<script def>
{
  "navigationBarTitleText": "Switchbot"
}
</script>

<script setup>
// swb-b4 (2026-11-29): like b3, plus a whole-house power
// line (Remo E, via the listener's Zabbix mirror) and a
// 60 s auto-refresh of the status while the page is open
// (user requests 2026-11-29). On the listener side the
// hub, the aircon/TV plugs and the house power are read
// from the user's Zabbix first; the SwitchBot API is
// only the fallback for the values Zabbix mirrors.
// swb-b3 (2026-11-27): SwitchBot status viewer + bedroom AC
// remote for Rokid Glasses. Design: switchbot-laptop/
// AIUI-DESIGN.md (user-approved 2026-11-27); b2 UI redesign
// user-specced and device-driven the same day; b3 keeps the
// AC edit flow on the status screen itself (no screen
// change, user request on the b2 device check).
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
// (the listener's record): IR is one-way and the AC's real
// state cannot be read back.
// One screen only: status (hub temp/humidity, plugs
// read-only, and a menu whose AC row itself shows the last
// sent state, e.g. ▶エアコン:off:暖房:30℃, or
// ▶エアコン:--:--:--℃ when nothing was ever sent). Tapping
// the AC row starts the edit flow IN PLACE on that row —
// the plugs and hub lines stay on screen — with a cursor
// that moves right on tap and left on BACK:
//   エアコン[off]暖房:30℃   power field (swipe: on/off)
//   tap with off -> send OFF, back to status
//   tap with on  -> mode field
//   エアコン:on[暖房]30℃    mode field (swipe cycles
//                            暖房/冷房/除湿/自動 — no fan,
//                            user decision 2026-11-27)
//   tap -> temp field
//   エアコン:on:暖房[30℃]   temp field (swipe: -/+1 deg)
//   tap -> send, back to status
// Edits are a working copy only: leaving the edit flow
// without sending discards them, and the AC row always
// renders the last SENT state again.
// BACK in this agent (user decision 2026-11-27): BACK only
// moves the cursor left / steps back inside the edit flow;
// the tap/swipe-then-BACK pass-through of the other agents
// is NOT used here. On the status screen BACK is never
// consumed — it exits the agent.
// Tap detection is the odk-b7 form: GlobalHook keyUp arms a
// 500 ms timer that fires the tap, Enter keyUp confirms at
// once, and any arrow keyDown/keyUp cancels the arm (a long
// swipe's late ArrowDown keyUp used to fire a spurious tap).
const MODES = ['heat', 'cool', 'dry', 'auto'];
const MODE_LABEL = { heat: '暖房', cool: '冷房', dry: '除湿', auto: '自動' };
function hhmm(ms) {
  const d = new Date(ms);
  return ('0' + d.getHours()).slice(-2) + ':' + ('0' + d.getMinutes()).slice(-2);
}
function fmtNum(n) { return String(Math.round(n * 10) / 10); }
function fmtW(w) { return String(Math.round(w * 10) / 10) + 'W'; }

export default {
  data: {
    build: 'swb-b4',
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
  _sel: 0,
  _editing: false,
  _field: 0,
  _wPower: 'off',
  _wMode: 'heat',
  _wTemp: 26,
  _hub: null,
  _house: null,
  _plugs: null,
  _ac: null,
  _fetchedAt: 0,
  _fresh: false,
  _msg: '',
  _sending: false,
  _tapTimer: null,
  _tapLockUntil: 0,
  _pollTimer: null,
  _tickTimer: null,
  _pollLeft: 0,
  pollMs: 3000,
  onLoad() {
    this._pollLeft = 20;
    this.render();
    this.fetchStatus();
    this.startTick();
  },
  onUnload() {
    if (this._tickTimer) { clearTimeout(this._tickTimer); this._tickTimer = null; }
    if (this._pollTimer) { clearTimeout(this._pollTimer); this._pollTimer = null; }
  },
  // Re-fetch the status every 60 s while the page is open
  // (user request 2026-11-29). The poll loop below chases
  // the listener's fresh snapshot after each tick.
  startTick() {
    if (this._tickTimer) clearTimeout(this._tickTimer);
    this._tickTimer = setTimeout(() => {
      this._tickTimer = null;
      this.refresh();
      this.startTick();
    }, 60000);
  },
  acRowText() {
    if (!this._ac) return 'エアコン:--:--:--℃';
    return 'エアコン:' + this._ac.power + ':' + MODE_LABEL[this._ac.mode]
      + ':' + this._ac.temp + '℃';
  },
  editLine() {
    const m = MODE_LABEL[this._wMode];
    if (this._field === 0) {
      return 'エアコン[' + this._wPower + ']' + m + ':' + this._wTemp + '℃';
    }
    if (this._field === 1) {
      return 'エアコン:' + this._wPower + '[' + m + ']' + this._wTemp + '℃';
    }
    return 'エアコン:' + this._wPower + ':' + m + '[' + this._wTemp + '℃]';
  },
  menuLine(label, idx) {
    return (this._sel === idx ? '▶ ' : '　') + label;
  },
  render() {
    const lines = [];
    let foot = this.data.build;
    lines.push(this._hub
      ? '室温 ' + fmtNum(this._hub.temp) + '℃ 湿度 ' + fmtNum(this._hub.hum) + '%'
      : '室温 取得中…');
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
    if (this._house) lines.push('家全体 ' + fmtW(this._house.w));
    lines.push('');
    if (this._msg) lines.push(this._msg);
    if (this._editing) {
      lines.push(this.editLine());
      foot += ' スワイプ:変更 タップ:決定 BACK:戻る';
    } else {
      lines.push(this.menuLine(this.acRowText(), 0));
      lines.push(this.menuLine('状態を更新', 1));
      foot += this._fetchedAt
        ? ' ' + hhmm(this._fetchedAt) + '取得 スワイプ:選択 タップ:実行'
        : ' スワイプ:選択 タップ:実行';
    }
    const patch = { head: 'SwitchBot', footLine: foot };
    for (let k = 0; k < 14; k++) {
      patch['L' + k] = lines[k] || '';
      patch['L' + k + 'c'] = patch['L' + k] ? 'line' : 'line gone';
    }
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
            if (d.house) this._house = d.house;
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
  enterEdit() {
    if (this._ac) {
      this._wPower = this._ac.power;
      this._wMode = this._ac.mode;
      this._wTemp = this._ac.temp;
    } else {
      this._wPower = 'off';
      this._wMode = 'heat';
      this._wTemp = 26;
    }
    if (MODES.indexOf(this._wMode) < 0) this._wMode = 'heat';
    this._field = 0;
    this._editing = true;
    this._msg = '';
  },
  exitEdit() {
    this._editing = false;
    this._sel = 0;
    this._msg = '';
    this.render();
    this.refresh();
  },
  sendAc(power, mode, temp) {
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
            this.exitEdit();
          } else {
            this._msg = '送信失敗';
            this.render();
          }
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
    if (this._sending) return;
    if (!this._editing) {
      if (this._sel === 0) {
        this.enterEdit();
      } else {
        this._msg = '';
        this.refresh();
      }
    } else if (this._field === 0) {
      if (this._wPower === 'off') {
        this.sendAc('off', this._wMode, this._wTemp);
        return;
      }
      this._field = 1;
    } else if (this._field === 1) {
      this._field = 2;
    } else {
      this.sendAc('on', this._wMode, this._wTemp);
      return;
    }
    this.render();
  },
  doSwipe(down) {
    if (!this._editing) {
      this._sel = (this._sel + (down ? 1 : -1) + 2) % 2;
    } else if (this._field === 0) {
      this._wPower = down ? 'off' : 'on';
    } else if (this._field === 1) {
      const n = MODES.length;
      let i = MODES.indexOf(this._wMode);
      if (i < 0) i = 0;
      this._wMode = MODES[(i + (down ? 1 : -1) + n) % n];
    } else {
      this._wTemp += down ? -1 : 1;
      if (this._wTemp < 16) this._wTemp = 16;
      if (this._wTemp > 30) this._wTemp = 30;
    }
    this.render();
  },
  goBack() {
    // Edit flow only: BACK moves the cursor one field left,
    // and from the power field out of the edit flow (unsent
    // edits are discarded). Outside the edit flow BACK is
    // never consumed (handled in onKeyUp) — it exits.
    if (this._field === 2) {
      this._field = 1;
      this._msg = '';
      this.render();
    } else if (this._field === 1) {
      this._field = 0;
      this._msg = '';
      this.render();
    } else {
      this.exitEdit();
    }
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
    // BACK: inside the edit flow it is always consumed and
    // steps one field left. Outside the edit flow it is NOT
    // consumed, so the agent exits (user decision
    // 2026-11-27: no tap/swipe-then-BACK pass-through rule
    // in this agent; ▶ state BACK = exit).
    if (code === 'Backspace' || code === 'Escape' || code === 'BrowserBack'
        || code === 'Back' || code === 'GoBack' || kc === 4 || kc === 27) {
      if (!this._editing) return;
      event.preventDefault();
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
