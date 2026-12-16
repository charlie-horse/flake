// Runs at every start, next to the server in the same container, over
// Uptime Kuma's socket.io API. On the first start it creates the admin user
// from KUMA_USERNAME and KUMA_PASSWORD. Then it turns off Uptime Kuma's own
// login (authentik guards the public host) and trusts the proxy headers.
// Retries until the server answers, then exits.
const { io } = require("/app/node_modules/socket.io-client");

const username = process.env.KUMA_USERNAME;
const password = process.env.KUMA_PASSWORD;

const call = (socket, ...args) => socket.timeout(10000).emitWithAck(...args);

async function configure(socket) {
  if (await call(socket, "needSetup")) {
    const res = await call(socket, "setup", username, password);
    if (!res.ok) throw new Error(`setup: ${res.msg}`);
    console.log("uptime-kuma setup: admin created");
  }
  const login = await call(socket, "login", { username, password });
  if (!login.ok) throw new Error(`login: ${login.msg}`);
  const { data } = await call(socket, "getSettings");
  if (data.disableAuth && data.trustProxy) return;
  const res = await call(
    socket,
    "setSettings",
    { ...data, disableAuth: true, trustProxy: true },
    password,
  );
  if (!res.ok) throw new Error(`setSettings: ${res.msg}`);
  console.log("uptime-kuma setup: own login off, proxy trusted");
}

function attempt() {
  const socket = io("http://127.0.0.1:3001", {
    reconnection: false,
    transports: ["websocket"],
  });
  const retry = (e) => {
    if (e) console.log(`uptime-kuma setup: ${e.message}, retrying`);
    socket.close();
    setTimeout(attempt, 5000);
  };
  socket.on("connect_error", () => retry());
  // The server registers its handlers right after it sends "info".
  socket.once("info", () =>
    configure(socket).then(() => socket.close(), retry),
  );
}

attempt();
