// Nothing in a comparison may reach the network. Node's fetch ignores HTTPS_PROXY, which stops the
// native build, so it fails here in the same way.
export const deadProxy = 'http://127.0.0.1:9';
globalThis.fetch = async () => {
	throw new TypeError('fetch failed');
};
