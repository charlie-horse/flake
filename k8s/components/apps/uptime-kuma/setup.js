// First start only: creates Uptime Kuma's admin user from KUMA_USERNAME and
// KUMA_PASSWORD (Uptime Kuma's own setup step, over its socket.io API).
// Runs next to the server in the same container, retries until the server
// answers, and exits once a user exists.
const { io } = require("/app/node_modules/socket.io-client");

const username = process.env.KUMA_USERNAME;
const password = process.env.KUMA_PASSWORD;

function attempt() {
  const socket = io("http://127.0.0.1:3001", {
    reconnection: false,
    transports: ["websocket"],
  });
  const retry = () => {
    socket.close();
    setTimeout(attempt, 5000);
  };
  socket.on("connect_error", retry);
  socket.on("connect", () => {
    socket.emit("needSetup", (needSetup) => {
      if (!needSetup) {
        socket.close();
        return;
      }
      socket.emit("setup", username, password, (res) => {
        console.log(`admin setup: ${res.ok ? "done" : res.msg}`);
        res.ok ? socket.close() : retry();
      });
    });
  });
}

attempt();
