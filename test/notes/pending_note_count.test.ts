import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { dropNote, pendingNoteCount } from '../support/api.ts';
import { createTestDb } from '../support/test-db.ts';

describe('pendingNoteCount', () => {
	it('counts pending notes', () => {
		const db = createTestDb();
		assert.equal(pendingNoteCount(db), 0);

		dropNote(db, { source: 's', content: 'a', now: 1 });
		dropNote(db, { source: 's', content: 'b', now: 2 });
		assert.equal(pendingNoteCount(db), 2);

		db.close();
	});
});
