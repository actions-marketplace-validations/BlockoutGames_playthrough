import test from "node:test";
import assert from "node:assert/strict";
import { OFFER_KEY, offerSetup, type Answer } from "../../config/offer";

function memento() {
	const values = new Map<string, unknown>();
	return { values, get: <T>(key: string) => values.get(key) as T | undefined, update: async (key: string, value: unknown) => void values.set(key, value) };
}

test("offerSetup asks once, and Set up says to run init", async () => {
	const state = memento();
	let asked = 0;
	const ask = async (): Promise<Answer> => (asked++, "Set up");
	assert.equal(await offerSetup(state, false, ask), true);
	assert.equal(await offerSetup(state, false, ask), false);
	assert.equal(asked, 1);
});

test("offerSetup never asks in a project that has playthrough.toml", async () => {
	const state = memento();
	assert.equal(await offerSetup(state, true, async () => assert.fail("asked")), false);
	assert.equal(state.values.size, 0);
});

test("a dismissal and Not now are remembered too, and Never is kept as never", async () => {
	for (const answer of [undefined, "Not now", "Never for this workspace"] as Answer[]) {
		const state = memento();
		assert.equal(await offerSetup(state, false, async () => answer), false);
		assert.equal(state.values.get(OFFER_KEY), answer === "Never for this workspace" ? "never" : "asked");
		assert.equal(await offerSetup(state, false, async () => assert.fail("asked twice")), false);
	}
});
