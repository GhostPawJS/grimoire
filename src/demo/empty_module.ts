// Browser stand-in for Node built-ins in the demo bundle. The demo only opens
// in-memory databases, so file checks never run against a real path.
export const constants = { W_OK: 2 };
export function accessSync(): void {}
export function existsSync(): boolean {
	return false;
}
export default {};
