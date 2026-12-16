// Reruns for continuous runs. No vscode import, so the tests run in plain Node.

/**
 * A function that runs `job`, one run at a time: calls during a run make one more run after it,
 * however many there were. Each call's promise ends when the runs it waits for are done.
 */
export function coalesce(job: () => Promise<void>): () => Promise<void> {
	let running: Promise<void> | undefined;
	let again = false;
	const loop = async () => {
		try {
			do {
				again = false;
				await job();
			} while (again);
		} finally {
			running = undefined;
		}
	};
	return () => {
		if (running) again = true;
		else running = loop();
		return running;
	};
}
