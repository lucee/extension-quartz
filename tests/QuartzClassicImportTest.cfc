/**
 * Regression tests for LDEV-5619:
 * - importing classic scheduled tasks and pausing them must not leave hasTasks() true or pause
 *   running Quartz jobs when import is triggered a second time.
 * - the automatic first migration (QuartzGateway.ensureConfigFile()) must keep paused classic
 *   tasks as paused jobs.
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
                removeClassicTask( variables.taskName );
            } );

            it( "does not re-import or pause a Quartz job when import + pause runs twice", function() {
                addClassicTask( variables.taskName, false );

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

        describe( "LDEV-5619 automatic first migration keeps paused classic tasks", function() {

            beforeEach( function() {
                variables.activeName = "ldev5619-active-" & createUniqueId();
                variables.pausedName = "ldev5619-paused-" & createUniqueId();
                variables.configPath = getTempDirectory() & "quartz-ldev5619-first-" & createUniqueId() & ".json";
            } );
            afterEach( function() {
                removeClassicTask( variables.activeName );
                removeClassicTask( variables.pausedName );
                if ( fileExists( variables.configPath ) ) fileDelete( variables.configPath );
            } );

            it( "writes both the active and the paused classic task into the new config file", function() {
                if ( len( server.system.environment.QUARTZ_CONFIGFILE ?: "" ) ) skip( "QUARTZ_CONFIGFILE overrides the gateway config file" );

                addClassicTask( variables.activeName, false );
                addClassicTask( variables.pausedName, true );
                expect( fileExists( variables.configPath ) ).toBeFalse();

                // gateway init() calls ensureConfigFile() when the config file does not exist yet
                var gw = new org.lucee.extension.quartz.QuartzGateway();
                gw.init( "quartz-task", { "custom": { "configFile": variables.configPath } }, new org.lucee.extension.quartz.QuartzGateway() );

                expect( fileExists( variables.configPath ) ).toBeTrue( "first migration should create the config file" );
                var config = deserializeJSON( fileRead( variables.configPath ) );
                var activeSlug = org.lucee.extension.quartz.ClassicMigrator::toSlug( variables.activeName );
                var pausedSlug = org.lucee.extension.quartz.ClassicMigrator::toSlug( variables.pausedName );
                var found = {};
                loop array=config.jobs ?: [] item="local.job" {
                    found[ job.slug ?: "" ] = job;
                }
                expect( structKeyExists( found, activeSlug ) ).toBeTrue( "active classic task missing from the migrated config" );
                expect( structKeyExists( found, pausedSlug ) ).toBeTrue( "paused classic task missing from the migrated config" );
                expect( found[ activeSlug ].pause ?: false ).toBeFalse( "active classic task should be migrated with pause=false" );
                expect( found[ pausedSlug ].pause ?: false ).toBeTrue( "paused classic task should be migrated with pause=true" );
            } );
        } );
    }

    private void function addClassicTask( required string name, required boolean paused ) {
        var scheduler = getPageContext().getConfig().getScheduler();
        var startDate = new java:lucee.runtime.type.dt.DateImpl( createDate( 2099, 1, 1 ) );
        var startTime = new java:lucee.runtime.type.dt.TimeImpl( createTime( 6, 0, 0 ) );
        var classicTask = new java:lucee.runtime.schedule.ScheduleTaskImpl(
            scheduler,
            arguments.name,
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
            arguments.paused,
            false,
            false,
            ""
        );
        scheduler.addScheduleTask( classicTask, true );
    }

    private void function removeClassicTask( required string name ) {
        try {
            getPageContext().getConfig().getScheduler().removeScheduleTask( arguments.name, true );
        } catch ( any e ) {}
    }

    private string function getTriggerState( required any q, required string jobName ) {
        var qry = arguments.q.getTriggersAsQuery( false );
        loop query=qry {
            if ( qry.jobName == arguments.jobName ) return qry.state;
        }
        return "";
    }
}
