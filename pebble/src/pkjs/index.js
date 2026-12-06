// Use the Mac's Wi-Fi address. Example: http://192.168.1.50:8765/decks
var BRIDGE_URL = 'http://YOUR_BRIDGE_IP:8765/decks';
var pending = false;
var sending = false;
var lastPayload = "";
var lastSentAt = 0;

function deckLabel(deck) {
  if (!deck) return '--:--';
  switch (deck.state) {
    case 'playing':
      if (!Number.isFinite(deck.remaining) || deck.remaining < 0) return '--:--';
      var seconds = deck.remaining % 60;
      return Math.floor(deck.remaining / 60) + ':' + (seconds < 10 ? '0' : '') + seconds;
    case 'paused': return 'Paused';
    case 'looping': return 'Loop';
    case 'reverse': return 'Reverse';
    default: return '--:--';
  }
}

function send(status, decks) {
  var warning = 0;
  for (var i = 0; i < 2; i++) {
    var deck = decks[i];
    if (deck && deck.state === 'playing' && deck.endOfTrack === true) warning |= 1 << i;
  }
  var message = {
    DeckOne: deckLabel(decks[0]),
    DeckTwo: deckLabel(decks[1]),
    Status: status,
    NearEnd: warning
  };
  var payload = JSON.stringify(message);
  // Send warning changes immediately and repeat unchanged state as a heartbeat.
  if (payload === lastPayload && Date.now() - lastSentAt < 2000) return;
  sending = true;
  Pebble.sendAppMessage(message, function () {
    lastPayload = payload;
    lastSentAt = Date.now();
    sending = false;
  }, function () { sending = false; });
}

function poll() {
  if (pending || sending) return;
  if (!BRIDGE_URL || BRIDGE_URL.indexOf('YOUR_BRIDGE_IP') !== -1) return send('Set the bridge URL', []);
  var xhr = new XMLHttpRequest();
  pending = true;
  function failed() {
    pending = false;
    send('Mac unreachable', []);
  }
  xhr.onload = function () {
    pending = false;
    if (xhr.status !== 200) return failed();
    var data;
    try { data = JSON.parse(xhr.responseText); }
    catch (error) { return send('Invalid bridge data', []); }
    if (!data || !Array.isArray(data.decks)) return send('Invalid bridge data', []);
    send(data.live ? 'TIME LEFT' : 'Waiting for Mixxx', data.live ? data.decks : []);
  };
  xhr.onerror = xhr.ontimeout = failed;
  try {
    xhr.open('GET', BRIDGE_URL, true);
    xhr.timeout = 2500;
    xhr.send();
  } catch (error) {
    failed();
  }
}

Pebble.addEventListener('ready', function () {
  poll();
  setInterval(poll, 250);
});
Pebble.addEventListener('appmessage', function (event) {
  if (event.payload.Refresh) {
    lastPayload = "";
    poll();
  }
});
