import { describe, expect, it, vi } from "vitest";
import type { PublicClient } from "viem";
import { fetchTokenStates } from "../src/chain.js";

const TOKEN_A = "0x1111111111111111111111111111111111111111";
const TOKEN_B = "0x2222222222222222222222222222222222222222";
const OWNER = "0x3333333333333333333333333333333333333333";

/// `fetchTokenStates` only calls `multicall`, so tests fake just that method rather than
/// constructing a real client.
function fakeClient(multicall: unknown): PublicClient {
  return { multicall } as unknown as PublicClient;
}

describe("fetchTokenStates", () => {
  it("maps each token's balanceOf/decimals pair back to that same token, not an adjacent one", async () => {
    // Deliberately distinct values per token/field so a swapped index would fail the assertions.
    const multicall = vi.fn(async () => [111n, 6, 222n, 18]);
    const client = fakeClient(multicall);

    const states = await fetchTokenStates(client, [TOKEN_A, TOKEN_B], OWNER);

    expect(states.get(TOKEN_A)).toEqual({ balance: 111n, decimals: 6 });
    expect(states.get(TOKEN_B)).toEqual({ balance: 222n, decimals: 18 });
  });

  it("returns an empty map without calling multicall for an empty token list", async () => {
    const multicall = vi.fn();
    const client = fakeClient(multicall);

    const states = await fetchTokenStates(client, [], OWNER);

    expect(states.size).toBe(0);
    expect(multicall).not.toHaveBeenCalled();
  });
});
