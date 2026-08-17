// 3 instances behind nginx least_conn. Scale-up = raise the loop bound
// AND add matching server lines to the nginx upstream block.
const mk = (n) => ({
  name: `river-${n}`,
  script: 'server.js',
  cwd: __dirname,
  node_args: '--env-file=.env',
  env: { PORT: 3000 + n },
  kill_timeout: 10000, // let server.close() drain in-flight requests
});

module.exports = { apps: [1, 2, 3].map(mk) };
