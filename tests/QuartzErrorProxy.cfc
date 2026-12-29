/**
 * Test seam for QuartzUnscheduledJobTest (LDEV-7233), not a spec. Attaches a scheduler listener.
 */
component extends="org.lucee.extension.quartz.Quartz" {
	public function attachListener( required any listener ) {
		variables.scheduler.getListenerManager().addSchedulerListener( javaCast( "org.quartz.SchedulerListener", arguments.listener ) );
	}
}
