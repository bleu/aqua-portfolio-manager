import { readFileSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { AQUA, TOKENS } from "../src/index.js";

// ponder.config.ts and .env.example stay hand-maintained -- this only checks that every address
// base-mainnet.json knows about still appears somewhere in each file, catching drift without
// owning their structure.
const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "..", "..", "..");

// Only token .address and feedProxy -- not AQUA or seedAggregator.
const tokenAndFeedAddresses = TOKENS.flatMap((t) => [t.address, t.feedProxy]).map((a) => a.toLowerCase());
// AQUA and the Chainlink proxy/aggregator addresses the indexer's ChainlinkProxy/
// ChainlinkAggregatorSeed contracts watch directly -- not token .address, since the indexer no
// longer tracks ERC20 Transfer events at all (see apps/indexer/README.md's own "Limits" section).
const indexerAddresses = [AQUA, ...TOKENS.flatMap((t) => [t.feedProxy, t.seedAggregator])].map((a) => a.toLowerCase());

function checkFile(relPath: string, expected: string[]): string[] {
  const content = readFileSync(resolve(repoRoot, relPath), "utf8").toLowerCase();
  return expected.filter((addr) => !content.includes(addr));
}

let failed = false;
for (const [relPath, expected] of [
  ["apps/indexer/ponder.config.ts", indexerAddresses],
  ["apps/arbitrageur/.env.example", tokenAndFeedAddresses],
] as const) {
  const missing = checkFile(relPath, expected);
  if (missing.length > 0) {
    failed = true;
    console.error(`${relPath}: missing or stale address(es): ${missing.join(", ")}`);
  }
}

if (failed) {
  console.error("\nSome address in packages/addresses/base-mainnet.json isn't reflected in the file(s) above.");
  console.error("Update the file by hand to match, or update base-mainnet.json if the source itself is stale.");
  process.exit(1);
}
console.log("ponder.config.ts and .env.example match packages/addresses/base-mainnet.json.");
