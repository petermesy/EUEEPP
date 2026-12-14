const { start } = require('./src/server');

start().catch((error) => {
  process.stderr.write(`API startup failed: ${error.message}\n`);
  process.exitCode = 1;
});
