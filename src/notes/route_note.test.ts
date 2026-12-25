import assert from 'node:assert/strict';
import { test } from 'node:test';
import { GrimoireNotFoundError, GrimoireValidationError, notes, write } from '../index.ts';
import { createTestDb } from '../lib/test-db.ts';

test('route and expire validate pending notes and preserve the recorded domain', (t) => {
	const db = createTestDb();
	t.after(() => db.close());
	const { id } = write.dropNote(db, { source: 'test', content: 'check' });
	for (const invalid of [0, -1, 0.5, Number.MAX_SAFE_INTEGER + 1]) {
		assert.throws(() => write.routeNote(db, invalid, 'ops/check'), GrimoireValidationError);
		assert.throws(() => write.expireNote(db, invalid, 'old'), GrimoireValidationError);
	}
	for (const domain of [
		'ops',
		'../ops',
		'ops/../x',
		'ops/',
		'ops/a--b',
		'Ops/check',
		'ops/check ',
		'a b/c',
		`ops/${'a'.repeat(65)}`,
	])
		assert.throws(() => write.routeNote(db, id, domain), GrimoireValidationError);
	assert.throws(() => write.expireNote(db, id, '  '), GrimoireValidationError);
	write.routeNote(db, id, 'ops-1/check-2');
	assert.equal(notes.pendingNotes(db)[0]?.domain, 'ops-1/check-2');
	write.expireNote(db, id, '  obsolete ');
	for (const target of [id, 999]) {
		assert.throws(() => write.routeNote(db, target, 'ops/new'), GrimoireNotFoundError);
		assert.throws(() => write.expireNote(db, target, 'again'), GrimoireNotFoundError);
		assert.throws(() => write.distill(db, target, null, 'done'), GrimoireNotFoundError);
	}
	const expired = notes.listNotes(db, { status: 'expired' })[0];
	assert.equal(expired?.reason, 'obsolete');
	assert.equal(expired?.domain, 'ops-1/check-2');
});

test('distill supports legacy paths, reasons and both together', (t) => {
	const db = createTestDb();
	t.after(() => db.close());
	const drop = () => write.dropNote(db, { source: 'test', content: 'check' }).id;
	const id = drop();
	assert.throws(() => write.distill(db, id), GrimoireValidationError);
	assert.throws(() => write.distill(db, id, '  ', '  '), GrimoireValidationError);
	write.distill(db, id, '/legacy');
	write.distill(db, drop(), null, '  merged ');
	write.distill(db, drop(), 'ops/check', ' verified ');
	assert.deepEqual(
		notes.listNotes(db, { status: 'distilled' }).map((n) => [n.distilledBy, n.reason]),
		[
			['ops/check', 'verified'],
			[null, 'merged'],
			['/legacy', undefined],
		],
	);
});
