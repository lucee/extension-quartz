/**
 * Regression test for LDEV-5619: importing classic scheduled tasks and pausing them must not
 * leave hasTasks() true or pause running Quartz jobs when import is triggered a second time.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

    function run() {
        describe( "LDEV-5619 classic task import ignores paused tasks on repeat import", function() {

            beforeEach( function() {
                variables.instances = [];
                variables.taskName = "ldev5619-test-" & createUniqueId();
            } );
            afterEach( function() {
                loop array=variables.instances item="local.q" {
                    try { q.stop(); } catch ( any e ) {}
                }
                try {
                    getPageContext().getConfig().getScheduler().removeScheduleTask( variables.taskName, true );
                } catch ( any e ) {}
            } );

            it( "does not re-import or pause a Quartz job when import + pause runs twice", function() {
                var scheduler = getPageContext().getConfig().getScheduler();
                var startDate = createObject( "java", "lucee.runtime.type.dt.DateImpl" ).init( createDate( 2099, 1, 1 ) );
                var startTime = createObject( "java", "lucee.runtime.type.dt.TimeImpl" ).init( createTime( 6, 0, 0 ) );
                var classicTask = createObject( "java", "lucee.runtime.schedule.ScheduleTaskImpl" ).init(
                    scheduler,
                    variables.taskName,
                    nullValue(),
                    startDate,
                    startTime,
                    nullValue(),
                    nullValue(),
                    "https://example.com/ldev5619.cfm",
                    javaCast( "int", -1 ),
                    "daily",
                    javaCast( "long", 50000 ),
                    nullValue(),
                    nullValue(),
                    false,
                    false,
                    false,
                    false,
                    false,
                    false,
                    false,
                    ""
                );
                scheduler.addScheduleTask( classicTask, true );

                expect( org.lucee.extension.quartz.ClassicMigrator::hasTasks() ).toBeTrue( "active classic task should be detected" );

                var path = getTempDirectory() & "quartz-ldev5619-" & createUniqueId() & ".json";
                fileWrite( path, serializeJSON( { "jobs": [], "listeners": [], "store": {} } ) );
                var q = new org.lucee.extension.quartz.Quartz( path );
                q.start();
                arrayAppend( variables.instances, q );

                // First import + pause classic tasks
                var jobs1 = org.lucee.extension.quartz.ClassicMigrator::translateTasksToJobs();
                var slug = org.lucee.extension.quartz.ClassicMigrator::toSlug( variables.taskName );
                var imported1 = false;
                loop array=jobs1 item="local.job" {
                    if ( ( job.slug ?: "" ) == slug ) {
                        q.addJob( job );
                        imported1 = true;
                    }
                }
                expect( imported1 ).toBeTrue( "first import should include the active classic task" );
                org.lucee.extension.quartz.ClassicMigrator::pauseTasks();

                // Verify Quartz job is active (not paused) and hasTasks() no longer offers paused tasks
                expect( getTriggerState( q, slug ) ).toBe( "NORMAL" );
                expect( org.lucee.extension.quartz.ClassicMigrator::hasTasks() ).toBeFalse( "paused classic tasks must not keep the import hint visible" );

                // Second import must skip the paused classic task and leave the Quartz job running
                var jobs2 = org.lucee.extension.quartz.ClassicMigrator::translateTasksToJobs();
                loop array=jobs2 item="local.job" {
                    if ( ( job.slug ?: "" ) == slug ) {
                        q.addJob( job );
                    }
                }
                expect( getTriggerState( q, slug ) ).toBe( "NORMAL", "second import must not pause an already-imported Quartz job" );
            } );
        } );
    }

    private string function getTriggerState( required any q, required string jobName ) {
        var qry = arguments.q.getTriggersAsQuery( false );
        loop query=qry {
            if ( qry.jobName == arguments.jobName ) return qry.state;
        }
        return "";
    }
}
