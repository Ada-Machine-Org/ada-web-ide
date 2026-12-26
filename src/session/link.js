// SPDX-License-Identifier: AGPL-3.0-or-later
// Two browsers, connected directly: WebRTC data channels, encrypted by the browsers (DTLS).
// No STUN or TURN server is asked, so only addresses within one network are tried, and nobody else is contacted.
//
// How the connection data gets from one browser to the other is up to a signalling:
//   invite(offer, answered) -> { link, reply(code), withdraw() }   host; calls answered(answer) once, when the guest's answer is there
//   open(hash) -> { offer, answer(answer) -> code | null }         guest; a code has to be handed over by the person, null has been sent
// `pasted` does without any server. A relay would send what it gets instead, encrypted with the secret in the link, and call answered() itself.

const enc = new TextEncoder(), dec = new TextDecoder(), PIECE = 48000, FULL = 1 << 20
const GATHER = 3000                              // ms; without servers all addresses are there at once
export const supported = () => isSecureContext && typeof RTCPeerConnection === 'function' && !!crypto.subtle
const to64 = b => btoa(Array.from(b, x => String.fromCharCode(x)).join('')).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
const from64 = s => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0))

export class LinkError extends Error {}

export const pasted = {
  async invite(offer, answered) {
    const secret = crypto.getRandomValues(new Uint8Array(16)), key = await crypto.subtle.importKey('raw', secret, 'AES-GCM', false, ['decrypt']); let open = true
    return {
      secret, link: `${location.origin}${location.pathname}#join=${to64(secret)}.${to64(enc.encode(JSON.stringify(offer)))}`,
      async reply(code) {
        if (!open) throw new LinkError('This invitation is no longer valid. Invite again.')
        let answer
        try { const b = from64(code.replace(/\s+/g, '')); answer = JSON.parse(dec.decode(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: b.slice(0, 12) }, key, b.slice(12)))) } catch { throw new LinkError('This is not the reply to this link. Copy the whole code, and the one that belongs to this invitation.') }
        open = false; await answered(answer)
      },
      withdraw() { open = false },
    }
  },
  async open(hash) {
    let secret, offer
    try { const [a, b] = hash.replace(/^#?join=/, '').split('.'); secret = from64(a); offer = JSON.parse(dec.decode(from64(b))); if (secret.length !== 16) throw 0 } catch { throw new LinkError('The link is incomplete. Copy it once more, as a whole.') }
    return {
      secret, offer,
      async answer(answer) {
        const iv = crypto.getRandomValues(new Uint8Array(12)), key = await crypto.subtle.importKey('raw', secret, 'AES-GCM', false, ['encrypt'])
        const box = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv }, key, enc.encode(JSON.stringify(answer)))), all = new Uint8Array(12 + box.length); all.set(iv); all.set(box, 12); return to64(all)
      },
    }
  },
}

/**
 * Twelve characters that are the same on both sides only if nobody sits in between: made from the certificates the two browsers really use.
 * Making them is slow on purpose, so that nobody can search for certificates that give the same ones.
 */
async function comparison(prints, secret) {
  const key = await crypto.subtle.importKey('raw', enc.encode([...prints].sort().join()), 'PBKDF2', false, ['deriveBits'])
  const b = new Uint8Array(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: secret, iterations: 300000 }, key, 96))
  return Array.from(b, x => '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'[x & 31]).join('').replace(/(....)(?=.)/g, '$1-')
}

/** One connection: send(value), onmessage(value), onclose(), onshaky(boolean), code (see comparison) */
export class Line {
  constructor(pc, limit) {
    this.pc = pc; this.limit = limit; this.out = []; this.early = []; this.part = ''; this.open = false; this.closed = false
    this.opened = new Promise((ok, no) => { this.isOpen = ok; this.isLost = no }); this.opened.catch(() => {})
    pc.addEventListener('connectionstatechange', () => { const s = pc.connectionState; if (this.open) { this.onshaky?.(s === 'disconnected'); if (s === 'failed') this.close() } })
  }
  use(channel) {
    this.channel = channel; channel.bufferedAmountLowThreshold = FULL / 4
    channel.onopen = () => { this.open = true; this.isOpen(this) }; if (channel.readyState === 'open') channel.onopen()
    channel.onbufferedamountlow = () => this.pump(); channel.onclose = () => this.close(); channel.onmessage = e => this.take(e.data)
  }
  send(value) {
    const s = JSON.stringify(value)
    for (let i = 0, e; i < s.length; i = e) { e = Math.min(i + PIECE, s.length); if (e < s.length && (s.charCodeAt(e - 1) & 0xfc00) === 0xd800) e--; this.out.push((e < s.length ? '+' : '.') + s.slice(i, e)) }      // half a character would be lost on the way
    this.pump()
  }
  pump() { try { while (this.out.length && this.channel?.readyState === 'open' && this.channel.bufferedAmount < FULL) this.channel.send(this.out.shift()) } catch { this.close() } }
  take(data) {
    if (this.closed) return
    if (typeof data !== 'string' || !/^[+.]/.test(data) || this.part.length + data.length > this.limit) return this.close()
    this.part += data.slice(1); if (data[0] === '+') return
    let v; try { v = JSON.parse(this.part) } catch { return this.close() }
    this.part = ''; if (!v || typeof v !== 'object') return this.close(); if (this.hear) this.hear(v); else if (this.early.push(v) > 50) this.close()
  }
  /** What came before somebody listened is not lost. */
  set onmessage(f) { this.hear = f; while (f && this.early.length && this.hear === f) f(this.early.shift()) }
  /** After what was sent has left */
  async finish() { for (let i = 0; i < 20 && !this.closed && (this.out.length || this.channel?.bufferedAmount); i++) await new Promise(r => setTimeout(r, 50)); setTimeout(() => this.close(), 100) }
  close() { if (this.closed) return; this.closed = true; this.isLost(new LinkError('The connection was closed.')); this.pc.close(); if (this.open) this.onclose?.() }
}

const connection = () => new RTCPeerConnection({ iceServers: [] })
/** All own addresses are part of what goes to the other side, so it is needed only once. */
async function described(m, pc) {
  if (pc.iceGatheringState !== 'complete') await new Promise(r => { const t = setTimeout(r, GATHER); pc.addEventListener('icegatheringstatechange', () => { if (pc.iceGatheringState === 'complete') { clearTimeout(t); r() } }) })
  try { return m.call('essence', { description: pc.localDescription.sdp }) } catch (e) { console.info(e); throw new LinkError('This browser found no network to connect over. Check that you are online.') }
}
const describe = (m, essence, offer) => { try { return { type: offer ? 'offer' : 'answer', sdp: m.call('description', { essence, offer }) } } catch (e) { console.info(e); throw new LinkError(offer ? 'The link is damaged. Copy it once more, as a whole.' : 'The reply code is damaged.') } }

/** Host: a link for one guest. -> { link, reply(code), line, withdraw() }; line.opened resolves when the guest is connected. */
export async function invite(m, signalling = pasted, limit = 4e6) {
  const pc = connection(), line = new Line(pc, limit)
  try {
    line.use(pc.createDataChannel('session')); await pc.setLocalDescription(await pc.createOffer()); const mine = await described(m, pc)
    const s = await signalling.invite(mine, async answer => { const d = describe(m, answer, false); line.code = await comparison([mine[2], answer[2]], s.secret); await pc.setRemoteDescription(d) })
    return { link: s.link, reply: c => s.reply(c), line, withdraw() { s.withdraw(); line.close() } }
  } catch (e) { pc.close(); throw e }
}
/** Guest: -> { code: what to hand over, or null; line } */
export async function answer(m, hash, signalling = pasted, limit = 1e8) {
  const s = await signalling.open(hash), d = describe(m, s.offer, true), pc = connection(), line = new Line(pc, limit)
  try {
    pc.ondatachannel = e => line.use(e.channel); await pc.setRemoteDescription(d); await pc.setLocalDescription(await pc.createAnswer())
    const mine = await described(m, pc); line.code = await comparison([s.offer[2], mine[2]], s.secret); return { code: await s.answer(mine), line }
  } catch (e) { pc.close(); throw e }
}
