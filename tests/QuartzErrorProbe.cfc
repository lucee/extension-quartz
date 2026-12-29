/**
 * Test seam for QuartzUnscheduledJobTest (LDEV-7233), not a spec. Records the errors ManualRunListener would log.
 */
component extends="org.lucee.extension.quartz.ManualRunListener" {

	variables.logged = [];
	variables.seen = 0;

	public void function schedulerError( msg, cause ) {
		super.schedulerError( argumentCollection = arguments );
		variables.seen++;
	}

	private void function logError( required string text, cause ) {
		arrayAppend( variables.logged, arguments.text );
	}

	public array function getLogged() { return variables.logged; }
	public numeric function getSeen() { return variables.seen; }
}
