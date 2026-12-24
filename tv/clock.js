'use strict';
// Prints the time from the first NTP server that answers, in Unix seconds.
// lockout.sh blocks the LG service the TV would set its clock from.
var dgram = require('dgram');
var SERVERS = ['0.pool.ntp.org', '1.pool.ntp.org', '2.pool.ntp.org'];
var NTP_TO_UNIX = 2208988800;
var OLDEST = 1767225600; // 2026-01-01: an earlier answer is wrong

function ask(i) {
  if (i === SERVERS.length) process.exit(1);
  var socket = dgram.createSocket('udp4');
  var request = Buffer.alloc ? Buffer.alloc(48) : new Buffer(48); // old webOS has an old node
  request.fill(0);
  request[0] = 0x23; // version 4, client
  require('crypto').randomBytes(8).copy(request, 40); // a real reply repeats it
  var timer = setTimeout(next, 3000);
  var moved = false;
  function next() {
    if (moved) return;
    moved = true;
    clearTimeout(timer);
    socket.close();
    ask(i + 1);
  }
  socket.on('error', next);
  socket.on('message', function (reply) {
    if (reply.length < 48 || (reply[0] & 7) !== 4 || reply[0] >> 6 === 3) return;
    if (reply[1] < 1 || reply[1] > 15 || !reply.slice(24, 32).equals(request.slice(40))) return;
    var seconds = reply.readUInt32BE(40) - NTP_TO_UNIX;
    if (seconds < 0) seconds += 0x100000000; // from 2036 on
    if (seconds < OLDEST) return;
    console.log(seconds);
    process.exit(0);
  });
  socket.send(request, 0, 48, 123, SERVERS[i], function (err) { if (err) next(); });
}
ask(0);
