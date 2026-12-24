/**
 * Test seam for QuartzWatcherTest (LDEV-7227), not a spec.
 * Every active deploy watcher asks for the state once per check, so the threads that call getState()
 * within one check interval are the active watchers.
 */
component extends="org.lucee.extension.quartz.Quartz" {

	variables.stateCallers = createObject( "java", "java.util.concurrent.ConcurrentHashMap" ).init();

	public string function getState() {
		variables.stateCallers.put( createObject( "java", "java.lang.Thread" ).currentThread().getId(), true );
		return super.getState();
	}

	public void function resetStateCallers() {
		variables.stateCallers.clear();
	}

	public numeric function countStateCallers() {
		return variables.stateCallers.size();
	}
}
