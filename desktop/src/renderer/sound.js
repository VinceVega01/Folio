window.FolioSound = (() => {
  let ctx = null;
  function getCtx() {
    if (!ctx) {
      const AudioCtx = window.AudioContext || window.webkitAudioContext;
      if (AudioCtx) ctx = new AudioCtx();
    }
    return ctx;
  }

  function tone(freq, durationMs, delayMs = 0, type = 'sine', volume = 0.16) {
    const audio = getCtx();
    if (!audio) return;
    if (audio.state === 'suspended') {
      audio.resume().catch(() => {});
    }
    const now = audio.currentTime + delayMs / 1000;
    const osc = audio.createOscillator();
    const gain = audio.createGain();
    osc.type = type;
    osc.frequency.setValueAtTime(freq, now);
    gain.gain.setValueAtTime(0.0001, now);
    gain.gain.exponentialRampToValueAtTime(volume, now + 0.01);
    gain.gain.exponentialRampToValueAtTime(0.0001, now + durationMs / 1000);
    osc.connect(gain);
    gain.connect(audio.destination);
    osc.start(now);
    osc.stop(now + durationMs / 1000 + 0.02);
  }

  const PRESETS = {
    beep: { label: 'Einfaches Piep', play: () => tone(1040, 110, 0, 'sine') },
    ping: { label: 'Helles Ping', play: () => tone(1480, 140, 0, 'triangle') },
    doubleBeep: { label: 'Doppelpiep', play: () => { tone(880, 85, 0); tone(1120, 95, 115); } },
    tripleBeep: { label: 'Dreifach-Piep', play: () => { tone(920, 70, 0); tone(1080, 70, 95); tone(1280, 90, 190); } },
    horn: { label: 'Tröte / Hupe', play: () => { tone(260, 180, 0, 'sawtooth', 0.11); tone(220, 210, 160, 'sawtooth', 0.11); } },
    errorLow: { label: 'Tiefer Fehlerton', play: () => { tone(180, 220, 0, 'square', 0.09); } },
    silent: { label: 'Stumm', play: () => {} }
  };

  function playEvent(eventName, settings) {
    if (!settings || !settings.soundEnabled) return;
    const soundCfg = settings.soundSettings || {};
    const custom = soundCfg.customFiles && soundCfg.customFiles[eventName];
    if (custom && custom.filename) {
      const audio = new Audio(`folio-media://sounds/${encodeURIComponent(custom.filename)}`);
      audio.play().catch(() => {});
      return;
    }
    const presetKey = soundCfg[eventName] || 'beep';
    const preset = PRESETS[presetKey];
    if (preset) preset.play();
  }

  function previewPreset(presetKey, customFilename = null) {
    if (customFilename) {
      const audio = new Audio(`folio-media://sounds/${encodeURIComponent(customFilename)}`);
      audio.play().catch(() => {});
      return;
    }
    const p = PRESETS[presetKey];
    if (p) p.play();
  }

  return { PRESETS, playEvent, previewPreset };
})();
