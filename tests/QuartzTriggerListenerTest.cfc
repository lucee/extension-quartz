/**
 * Regression tests for LDEV-6466 (and LDEV-5357): registering org.quartz.TriggerListener
 * components via the listeners config array, vetoing execution, and dual JobListener+TriggerListener CFCs.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

    variables.JOB              = "org.lucee.extension.quartz.example.SimpleJobExample";
    variables.JOB_LISTENER     = "testAdditional.QuartzProbeListener";
    variables.TRIGGER_LISTENER = "testAdditional.QuartzProbeTriggerListener";
    variables.DUAL_LISTENER    = "testAdditional.QuartzProbeDualListener";
    variables.CHILD_TRIGGER    = "testAdditional.QuartzProbeChildTriggerListener";

    function run() {
        describe( "TriggerListener support (LDEV-6466)", function() {

            beforeEach( function() { variables.instances = []; } );
            afterEach( function() { stopAll(); } );

            it( "registers a TriggerListener from config and invokes triggerFired and triggerComplete", function() {
                var events = tempFile();
                var q = startScheduler( {
                    "jobs": [ { "label": "trigger probe", "slug": "tl-probe-fire", "component": variables.JOB, "interval": 1, "pause": false } ],
                    "listeners": [ { "component": variables.TRIGGER_LISTENER, "file": events, "name": "tl-fire" } ]
                } );

                expect( structKeyExists( q.getTriggerListeners( true ), "tl-fire" ) ).toBeTrue( "TriggerListener should be registered" );
                expect( structKeyExists( q.getListeners( true ), "tl-fire" ) ).toBeTrue( "getListeners() should include TriggerListener" );

                waitFor( events, "triggerComplete tl-probe-fire" );
                var log = readEvents( events );
                expect( log ).toInclude( "triggerFired tl-probe-fire" );
                expect( log ).toInclude( "veto:false tl-probe-fire" );
                expect( log ).toInclude( "triggerComplete tl-probe-fire" );
            } );

            it( "vetoes job execution when TriggerListener.vetoJobExecution() returns true and notifies JobListener.jobExecutionVetoed() (LDEV-5357)", function() {
                var triggerEvents = tempFile();
                var jobEvents = tempFile();
                var q = startScheduler( {
                    "jobs": [ { "label": "veto probe", "slug": "tl-probe-veto", "component": variables.JOB, "interval": 1, "pause": false } ],
                    "listeners": [
                        { "component": variables.TRIGGER_LISTENER, "file": triggerEvents, "name": "tl-veto", "veto": true },
                        { "component": variables.JOB_LISTENER, "file": jobEvents, "name": "jl-veto" }
                    ]
                } );

                waitFor( jobEvents, "vetoed tl-probe-veto" );
                expect( readEvents( triggerEvents ) ).toInclude( "veto:true tl-probe-veto" );
                expect( readEvents( jobEvents ) ).notToInclude( "wasExecuted tl-probe-veto" );
            } );

            it( "supports a component implementing both JobListener and TriggerListener and deletes both cleanly", function() {
                var events = tempFile();
                var q = startScheduler( {
                    "jobs": [ { "label": "dual probe", "slug": "tl-probe-dual", "component": variables.JOB, "interval": 1, "pause": false } ],
                    "listeners": [ { "component": variables.DUAL_LISTENER, "file": events, "name": "dual-listener" } ]
                } );

                expect( q.getListeners().len() ).toBe( 1, "dual listener should be deduplicated in getListeners()" );
                expect( structKeyExists( q.getTriggerListeners( true ), "dual-listener" ) ).toBeTrue();

                waitFor( events, "triggerComplete tl-probe-dual" );
                var log = readEvents( events );
                expect( log ).toInclude( "triggerFired tl-probe-dual" );
                expect( log ).toInclude( "jobToBeExecuted tl-probe-dual" );
                expect( log ).toInclude( "jobWasExecuted tl-probe-dual" );

                expect( q.deleteListener( "dual-listener" ) ).toBeTrue();
                expect( q.getListeners().len() ).toBe( 0 );
                expect( q.getTriggerListeners().len() ).toBe( 0 );
            } );

            it( "adds, deletes, and reloads TriggerListeners via addListener/deleteListener/loadConfig", function() {
                var events = tempFile();
                var path = getTempDirectory() & "quartz-tl-" & createUniqueId() & ".json";
                fileWrite( path, serializeJSON( { "jobs": [], "listeners": [] } ) );
                var q = new org.lucee.extension.quartz.Quartz( path );
                q.start();
                arrayAppend( variables.instances, q );

                q.addListener( { "component": variables.TRIGGER_LISTENER, "file": events, "name": "tl-dynamic" } );
                expect( q.getTriggerListeners().len() ).toBe( 1 );
                expect( q.getListeners().len() ).toBe( 1 );

                // reloadConfig() with empty listeners should remove it when file is primary
                fileWrite( path, serializeJSON( { "jobs": [], "listeners": [] } ) );
                q.loadConfig();
                expect( q.getTriggerListeners().len() ).toBe( 0 );
                expect( q.getListeners().len() ).toBe( 0 );
            } );

            it( "detects TriggerListener inherited via extends on an empty subclass", function() {
                var events = tempFile();
                var q = startScheduler( {
                    "jobs": [ { "label": "child trigger probe", "slug": "tl-probe-child", "component": variables.JOB, "interval": 1, "pause": false } ],
                    "listeners": [ { "component": variables.CHILD_TRIGGER, "file": events, "name": "tl-child" } ]
                } );

                expect( structKeyExists( q.getTriggerListeners( true ), "tl-child" ) ).toBeTrue( "subclass extending TriggerListener must be registered as a TriggerListener" );
                waitFor( events, "triggerComplete tl-probe-child" );
                expect( readEvents( events ) ).toInclude( "triggerFired tl-probe-child" );
            } );
        } );
    }

    private string function tempFile() {
        return getTempDirectory() & "quartz-tl-" & createUniqueId() & ".txt";
    }

    private string function readEvents( required string file ) {
        return fileExists( arguments.file ) ? fileRead( arguments.file ) : "";
    }

    private void function waitFor( required string file, required string line ) {
        loop from=1 to=100 index="local.i" {
            if ( find( arguments.line, readEvents( arguments.file ) ) ) return;
            sleep( 100 );
        }
        fail( "listener did not record [#arguments.line#], got [#readEvents( arguments.file )#]" );
    }

    private function startScheduler( required struct data ) {
        var path = getTempDirectory() & "quartz-tl-" & createUniqueId() & ".json";
        fileWrite( path, serializeJSON( arguments.data ) );
        var q = new org.lucee.extension.quartz.Quartz( path );
        q.start();
        arrayAppend( variables.instances, q );
        return q;
    }

    private void function stopAll() {
        loop array=variables.instances ?: [] item="local.q" {
            try { q.stop(); } catch ( any e ) {}
        }
        variables.instances = [];
    }
}
