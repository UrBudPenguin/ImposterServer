#!/usr/bin/env node
// WebSocket <-> UDP bridge for the web client: one UDP socket per browser connection,
// each Hazel packet is one binary frame. Path is ignored; Caddy routes /game* here.
const dgram = require('dgram');
const { WebSocketServer } = require('ws');

const WS_PORT   = parseInt(process.env.WS_PORT   || '22030', 10);
const WS_HOST   = process.env.WS_HOST   || '0.0.0.0';
const GAME_HOST = process.env.GAME_HOST || '127.0.0.1';
const GAME_PORT = parseInt(process.env.GAME_PORT || '22023', 10);
const IDLE_MS   = parseInt(process.env.IDLE_MS   || '60000', 10);

const wss = new WebSocketServer({ port: WS_PORT, host: WS_HOST });
let nextId = 1;

wss.on('connection', (ws, req) => {
    const id = nextId++;
    const peer = req.socket.remoteAddress;
    const udp = dgram.createSocket('udp4');
    let lastActivity = Date.now();

    console.log(`[${id}] open from ${peer}`);


    udp.on('message', (msg) => {
        lastActivity = Date.now();
        if (ws.readyState === ws.OPEN) {
            ws.send(msg, { binary: true });
        }
    });

    udp.on('error', (err) => {
        console.error(`[${id}] udp error: ${err.message}`);
        ws.close();
    });


    ws.on('message', (data, isBinary) => {
        if (!isBinary) return;
        lastActivity = Date.now();
        const buf = Buffer.isBuffer(data) ? data : Buffer.from(data);
        udp.send(buf, GAME_PORT, GAME_HOST, (err) => {
            if (err) console.error(`[${id}] send failed: ${err.message}`);
        });
    });



    const idleTimer = setInterval(() => {
        if (Date.now() - lastActivity > IDLE_MS) {
            console.log(`[${id}] idle, closing`);
            ws.close();
        }
    }, 5000);

    const cleanup = () => {
        clearInterval(idleTimer);
        try { udp.close(); } catch (_) {}
    };

    ws.on('close', () => { console.log(`[${id}] closed`); cleanup(); });
    ws.on('error', (err) => { console.error(`[${id}] ws error: ${err.message}`); cleanup(); });
});

console.log(`ws-udp bridge listening on ${WS_HOST}:${WS_PORT} -> ${GAME_HOST}:${GAME_PORT}`);
