// Veloscape web build: Bluetooth sensors in the browser (Web Bluetooth; Chrome / Edge on a PC, Mac or
// Android, not iPad / iPhone browsers). It stands in for the PC's Python bridge (bridge/veloscape_bridge.py)
// and speaks the same JSON messages, so the game's Devices code is unchanged:
//   game -> here : VBT.cmd('{"cmd": "hello"|"ping"|"scan"|"connect"|"disconnect"|"forget"|"sim"|"erg", ...}')
//   here -> game : VBT.take() = JSON array of {"type": "data"|"status"|"scan"|"log", ...} since the last call
// Roles: trainer (FTMS 0x1826: Indoor Bike Data + control point, SIM 0x11 / ERG 0x05; a power-only trainer
// gives readings without control), power (Cycling Power 0x1818, cadence from crank revolutions, power 0 once
// the cranks have been still 4 s), hr (0x180D). Zwift controllers are PC only.
// Differences from the bridge: a browser cannot scan in the background; SCAN opens the browser's own device
// picker and the chosen device joins the scan list (one per scan). Saved devices reconnect at start only
// where the browser offers navigator.bluetooth.getDevices(); otherwise pick them again each visit.
// tools/make_web_data.py copies this file into release/web; veloscape_shell.html loads it before the engine.
(function () {
	'use strict';
	const S_FTMS = 0x1826, S_POWER = 0x1818, S_HR = 0x180d;
	const C_BIKE = 0x2ad2, C_CP = 0x2ad9, C_POWER = 0x2a63, C_HR = 0x2a37;
	const SAVE_KEY = 'veloscape_bt_devices';
	const now = () => performance.now() / 1000;

	const out = [];                 // messages waiting for the game
	const known = {};               // device id -> {device, name, roles: []}
	const roles = {};               // role -> Dev
	const values = { power: 0, cadence: 0, hr: 0, speed: 0 };
	const updated = { power: 0, cadence: 0, hr: 0, speed: 0 };
	const source = {};
	let pmCadenceTime = 0;
	let ticking = false;
	const has = !!(navigator.bluetooth && navigator.bluetooth.requestDevice);

	function post(m) { out.push(m); if (out.length > 400) out.splice(0, out.length - 400); }
	function log(msg) { console.log('Bluetooth: ' + msg); post({ type: 'log', msg: msg }); }
	function saved() { try { return JSON.parse(localStorage.getItem(SAVE_KEY) || '{}'); } catch (e) { return {}; } }
	function save(s) { try { localStorage.setItem(SAVE_KEY, JSON.stringify(s)); } catch (e) { /* private mode */ } }

	function status() {
		const devs = {};
		for (const r in roles) devs[r] = roles[r].info();
		post({ type: 'status', version: 'web', simulate: false, bluetooth: has ? 'ok' : 'unsupported', devices: devs });
	}

	// ---- parsers (same as the bridge's) ------------------------------------------------------------
	function parseBike(dv) {
		const f = dv.getUint16(0, true); let o = 2; const r = {};
		if (!(f & 0x0001)) { r.speed = dv.getUint16(o, true) / 100; o += 2; }
		if (f & 0x0002) o += 2;
		if (f & 0x0004) { r.cadence = dv.getUint16(o, true) / 2; o += 2; }
		if (f & 0x0008) o += 2;
		if (f & 0x0010) o += 3;
		if (f & 0x0020) o += 2;
		if (f & 0x0040) { r.power = dv.getInt16(o, true); o += 2; }
		if (f & 0x0080) o += 2;
		if (f & 0x0100) o += 5;
		if (f & 0x0200) { r.hr = dv.getUint8(o); o += 1; }
		return r;
	}
	class Crank {
		constructor() { this.last = null; this.cadence = 0; this.lastChange = 0; this.moved = false; }
		stalled() { return this.moved && now() - this.lastChange > 4; }
		update(revs, t) {
			const n = now();
			if (this.last) {
				const dr = (revs - this.last[0]) & 0xffff, dt = ((t - this.last[1]) & 0xffff) / 1024;
				if (dr > 0 && dt > 0) {
					const c = 60 * dr / dt;
					if (c < 250) { this.cadence = c; this.lastChange = n; this.moved = true; }
				} else if (n - this.lastChange > 2.5) this.cadence = 0;
			}
			this.last = [revs, t];
			return this.cadence;
		}
	}
	function parsePower(dv, crank) {
		const f = dv.getUint16(0, true); const r = { power: dv.getInt16(2, true) }; let o = 4;
		if (f & 0x0001) o += 1;
		if (f & 0x0004) o += 2;
		if (f & 0x0010) o += 6;
		if ((f & 0x0020) && dv.byteLength >= o + 4) {
			r.cadence = crank.update(dv.getUint16(o, true), dv.getUint16(o + 2, true));
			if (crank.stalled()) r.power = 0;
		}
		return r;
	}
	function parseHr(dv) { return { hr: (dv.getUint8(0) & 1) ? dv.getUint16(1, true) : dv.getUint8(1) }; }
	function simCommand(grade, crr, cw) {
		const b = new DataView(new ArrayBuffer(7));
		b.setUint8(0, 0x11);
		b.setInt16(1, 0, true);
		b.setInt16(3, Math.round(Math.max(-0.4, Math.min(0.4, grade)) * 10000), true);
		b.setUint8(5, Math.round(crr * 10000) & 0xff);
		b.setUint8(6, Math.round(cw * 100) & 0xff);
		return b.buffer;
	}
	function ergCommand(w) {
		const b = new DataView(new ArrayBuffer(3));
		b.setUint8(0, 0x05);
		b.setInt16(1, Math.max(0, Math.min(2000, Math.round(w))), true);
		return b.buffer;
	}

	// ---- merging (bridge.on_data) ------------------------------------------------------------------
	function onData(role, vals) {
		const n = now();
		const d = roles[role];
		if (d) { if (d.count === 0) { console.log('Bluetooth: ' + role + ': first reading from ' + d.name + ' ' + JSON.stringify(vals)); post({ type: 'log', msg: d.name + ': readings coming in' }); } d.count++; d.lastData = n; }
		const preferPm = roles.power && roles.power.state === 'connected';
		for (const k in vals) {
			if (k === 'power' && role === 'trainer' && preferPm) continue;
			if (k === 'cadence' && role === 'power') pmCadenceTime = n;
			if (k === 'cadence' && role === 'trainer' && preferPm && n - pmCadenceTime < 5) continue;
			if (k === 'hr' && role !== 'hr' && roles.hr && roles.hr.state === 'connected') continue;
			values[k] = vals[k]; updated[k] = n; source[k] = role;
		}
	}

	// ---- one device in one role ----------------------------------------------------------------------
	class Dev {
		constructor(role, device) {
			this.role = role; this.device = device; this.id = device.id; this.name = device.name || 'Bluetooth device';
			this.state = 'connecting'; this.control = false; this.count = 0; this.lastData = 0;
			this.cp = null; this.queue = Promise.resolve(); this.crank = new Crank();
			this.lastSim = null; this.lastSimTime = -99; this.pendingSim = null;
			this.retry = 0; this.stopped = false; this.timer = null;
			this.onGone = () => this.lost();
			device.addEventListener('gattserverdisconnected', this.onGone);
		}
		info() { return { name: this.name, address: this.id, state: this.state, control: this.control }; }
		async start() {
			try {
				const server = this.device.gatt.connected ? this.device.gatt : await this.device.gatt.connect();
				if (this.stopped) return;
				await this.subscribe(server);
				this.state = 'connected'; this.retry = 0;
				log(this.role + ': ' + this.name + ' connected' + (this.role === 'trainer' ? (this.control ? ' (resistance control)' : ' (no resistance control)') : ''));
			} catch (e) {
				log(this.role + ': ' + this.name + ' - ' + (e.message || e));
				if (!this.stopped) this.again();
			}
			status();
		}
		async notify(server, svc, chr, fn) {
			const s = await server.getPrimaryService(svc);
			const c = await s.getCharacteristic(chr);
			c.addEventListener('characteristicvaluechanged', (ev) => { try { fn(ev.target.value); } catch (e) { /* short packet */ } });
			await c.startNotifications();
			return c;
		}
		async subscribe(server) {
			const r = this.role;
			if (r === 'hr') {
				await this.notify(server, S_HR, C_HR, (v) => onData('hr', parseHr(v)));
			} else if (r === 'power') {
				await this.notify(server, S_POWER, C_POWER, (v) => onData('power', parsePower(v, this.crank)));
			} else if (r === 'trainer') {
				let ftms = true;
				try { await server.getPrimaryService(S_FTMS); } catch (e) { ftms = false; }
				if (!ftms) {
					// a trainer without FTMS (power only): readings, no resistance control
					await this.notify(server, S_POWER, C_POWER, (v) => onData('trainer', parsePower(v, this.crank)));
					this.control = false;
					return;
				}
				await this.notify(server, S_FTMS, C_BIKE, (v) => onData('trainer', parseBike(v)));
				try {
					this.cp = await this.notify(server, S_FTMS, C_CP, (v) => this.cpReply(v));
					this.control = true;
					await this.write(new Uint8Array([0x00]).buffer);      // request control
					await this.write(new Uint8Array([0x07]).buffer);      // start / resume
				} catch (e) {
					this.control = false;
					log('trainer: no control point (' + (e.message || e) + ')');
				}
			} else {
				throw new Error('Zwift controllers work with the PC version only');
			}
		}
		cpReply(v) {
			if (v.byteLength >= 3 && v.getUint8(0) === 0x80 && v.getUint8(2) !== 0x01) {
				log('trainer: control point op 0x' + v.getUint8(1).toString(16) + ' result ' + v.getUint8(2));
				if (v.getUint8(1) === 0x00) { this.control = false; status(); }
			}
		}
		write(buf) {        // GATT writes one at a time: a second one while the first runs fails
			const run = () => (this.cp.writeValueWithResponse ? this.cp.writeValueWithResponse(buf) : this.cp.writeValue(buf));
			this.queue = this.queue.then(run, run);
			return this.queue;
		}
		setSim(grade, crr, cw) {
			if (!(this.control && this.state === 'connected' && this.cp)) return;
			const n = now(), key = Math.round(grade * 1000) / 1000;
			if (this.lastSim !== null && Math.abs(key - this.lastSim) < 0.001 && n - this.lastSimTime < 5) return;
			if (n - this.lastSimTime < 0.9) { this.pendingSim = [grade, crr, cw]; return; }
			this.pendingSim = null; this.lastSim = key; this.lastSimTime = n;
			this.write(simCommand(grade, crr, cw)).catch((e) => log('trainer: sim write failed: ' + (e.message || e)));
		}
		flushSim() {
			if (this.pendingSim && now() - this.lastSimTime >= 0.9) { const p = this.pendingSim; this.pendingSim = null; this.setSim(p[0], p[1], p[2]); }
		}
		setErg(w) {
			if (!(this.control && this.state === 'connected' && this.cp)) return;
			this.pendingSim = null;
			this.write(ergCommand(w)).then(() => { this.lastSim = null; }, (e) => log('trainer: erg write failed: ' + (e.message || e)));
		}
		lost() {
			if (this.stopped) return;
			this.state = 'connecting'; this.control = false; this.cp = null;
			log(this.role + ': ' + this.name + ' dropped out, reconnecting');
			status();
			this.again();
		}
		again() {
			clearTimeout(this.timer);
			const wait = [2, 4][this.retry] || 8;
			this.retry++;
			this.timer = setTimeout(() => { if (!this.stopped) this.start(); }, wait * 1000);
		}
		stop() {
			this.stopped = true; clearTimeout(this.timer);
			this.device.removeEventListener('gattserverdisconnected', this.onGone);
			// keep the link if another role still uses this device
			const shared = Object.values(roles).some((d) => d !== this && d.id === this.id);
			if (!shared) { try { this.device.gatt.disconnect(); } catch (e) { /* already gone */ } }
		}
	}

	// ---- commands ------------------------------------------------------------------------------------
	async function scan() {
		if (!has) {
			log('This browser has no Bluetooth. Use Chrome or Edge on a PC, Mac or Android (iPad browsers cannot).');
			post({ type: 'scan', devices: [], error: 'unsupported' });
			return;
		}
		let device;
		try {
			device = await navigator.bluetooth.requestDevice({
				filters: [{ services: [S_FTMS] }, { services: [S_POWER] }, { services: [S_HR] }],
				optionalServices: [S_FTMS, S_POWER, S_HR],
			});
		} catch (e) {
			// cancelled, or no user click (the picker needs one)
			log(e.name === 'NotFoundError' ? 'No device chosen.' : 'Bluetooth: ' + (e.message || e));
			postScan();
			return;
		}
		const entry = { device: device, name: device.name || 'Bluetooth device', roles: [] };
		known[device.id] = entry;
		try {
			const server = device.gatt.connected ? device.gatt : await device.gatt.connect();
			const svcs = await server.getPrimaryServices();
			const ids = svcs.map((s) => s.uuid.slice(4, 8).toLowerCase());
			if (ids.includes('1826')) entry.roles.push('trainer');
			if (ids.includes('1818')) entry.roles.push('power');
			if (ids.includes('180d')) entry.roles.push('hr');
		} catch (e) {
			log(entry.name + ': could not read its services (' + (e.message || e) + ')');
		}
		if (!entry.roles.length) entry.roles.push('unknown');
		postScan();
	}
	function postScan() {
		post({ type: 'scan', devices: Object.keys(known).map((id) => ({ address: id, name: known[id].name, rssi: '', roles: known[id].roles })) });
	}
	function connect(role, id, name) {
		if (role === 'controller' || role === 'controller2') { log('Zwift controllers work with the PC version only.'); return; }
		const k = known[id];
		if (!k) { log((name || 'That device') + ' is not available: scan for it again.'); return; }
		if (roles[role]) roles[role].stop();
		const d = new Dev(role, k.device);
		roles[role] = d;
		const s = saved(); s[role] = { id: id, name: k.name }; save(s);
		status();
		d.start();
	}
	function disconnect(role) {
		if (roles[role]) { roles[role].stop(); delete roles[role]; }
		const s = saved(); delete s[role]; save(s);
		status();
	}
	function forget() {
		for (const r in roles) { roles[r].stop(); delete roles[r]; }
		save({});
		status();
	}
	async function restore() {
		// Devices chosen on an earlier visit: only where the browser can list devices it already allowed.
		const s = saved();
		if (!has || !Object.keys(s).length || !navigator.bluetooth.getDevices) return;
		let list = [];
		try { list = await navigator.bluetooth.getDevices(); } catch (e) { return; }
		for (const role in s) {
			const dev = list.find((d) => d.id === s[role].id);
			if (!dev || roles[role]) continue;
			if (!known[dev.id]) known[dev.id] = { device: dev, name: dev.name || s[role].name, roles: [role] };
			connect(role, dev.id, s[role].name);
		}
	}
	function tick() {
		const n = now();
		for (const k of ['power', 'cadence', 'speed']) if (n - updated[k] > 3) values[k] = 0;
		if (n - updated.hr > 5) values.hr = 0;
		if (roles.trainer) roles.trainer.flushSim();
		post({ type: 'data', power: values.power, cadence: values.cadence, hr: values.hr, speed: values.speed, src: source });
	}
	function handle(m) {
		switch (m.cmd) {
		case 'hello':
			if (!ticking) {
				ticking = true;
				setInterval(tick, 250);
				setInterval(status, 1000);
				restore();
			}
			status();
			break;
		case 'ping': status(); break;
		case 'scan': scan(); break;
		case 'connect': connect(m.role, m.address, m.name); break;
		case 'disconnect': disconnect(m.role); break;
		case 'forget': forget(); break;
		case 'sim':
			if (roles.trainer) roles.trainer.setSim(+m.grade || 0, m.crr > 0 ? +m.crr : 0.004, m.cw > 0 ? +m.cw : 0.51);
			break;
		case 'erg': if (roles.trainer) roles.trainer.setErg(+m.watts || 0); break;
		}
	}

	window.VBT = {
		supported: has,
		cmd: function (json) { try { handle(JSON.parse(json)); } catch (e) { console.error('VBT', e); } },
		take: function () { if (!out.length) return ''; const s = JSON.stringify(out); out.length = 0; return s; },
	};
}());
