'use strict';
// Answers on the TV's bus for one LG service whose program lockout.sh replaced
// with a stub. The bus still lists such a service, so without this a caller
// waits for a reply that never comes. Every answer says "nothing here".
// If the name is still taken this exits with the error, and lockout.sh starts
// it again.
// Usage: NODE_PATH=/usr/lib/nodejs node answer.js <service>
// The set of calls to answer comes from Life's Good Without Spying 0.12.5
// (MIT, Copyright (c) 2026 Lewis Wood).

var ANSWERS = {
  'com.webos.service.admanager': {
    '/': {
      getAdid: {
        returnValue: true, IFA: '00000000-0000-0000-0000-000000000000', IFAType: 'wtaid',
        LMT: 'on', DNS: 'on', parentalControl: 'off', offUsageTime: 'off', recommendPromotion: 'off'
      }
    }
  },
  'com.webos.service.voiceconductor': {
    '/': { getSupportedLanguages: { returnValue: true, voiceEngines: {}, voiceLanguages: {} } },
    '/interactor': { register: { returnValue: true, subscribed: true } }
  },
  'com.webos.service.voiceinput': {
    '/setting': { getActivation: { returnValue: true, subscribed: true } }
  }
};

var palmbus = require('palmbus');
var name = process.argv[2];
var table = ANSWERS[name];
if (!table) throw new Error('no answers for ' + name);

// The private and the public side of the bus, or the one there is.
function connect() {
  var first;
  try { first = new palmbus.Handle(name, false); } catch (e) { return [new palmbus.Handle(name)]; }
  return [first, new palmbus.Handle(name, true)];
}

var handles = connect();
handles.forEach(function (handle) {
  Object.keys(table).forEach(function (category) {
    Object.keys(table[category]).forEach(function (method) { handle.registerMethod(category, method); });
  });
  handle.addListener('request', function (message) {
    var reply = (table[message.category()] || {})[message.method()];
    message.respond(JSON.stringify(reply || { returnValue: false, errorText: 'not supported' }));
  });
});
// Keeps the process up, and the handles from being collected.
setInterval(function () { return handles; }, 0x7fffffff);
