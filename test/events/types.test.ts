import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import type { SpellEventType } from '../support/api.ts';

describe('events/types', () => {
	it('loads the module', () => {
		const sample: SpellEventType = 'read';
		assert.ok(sample !== undefined);
	});
});
