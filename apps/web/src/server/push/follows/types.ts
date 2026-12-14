// Shared types for the Live Activity follow runtime.

import type { AckRecord } from "../../mutations/stores/ack-store.js";

/** Reads the Pulse-local acknowledgement of an alert fingerprint (the write runtime's ack store), or undefined. */
export type AckLookup = (fingerprint: string) => AckRecord | undefined;
