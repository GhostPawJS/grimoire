import { realpathSync } from 'node:fs';
import * as os from 'node:os';

/** The folder for temporary files by its real path: on macOS its usual name goes through a link. */
export const tmpdir = (): string => realpathSync(os.tmpdir());
