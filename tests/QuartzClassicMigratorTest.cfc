/**
 * Tests for LDEV-5618: importing classic Lucee scheduler.xml tasks via ClassicMigrator and the deploy folder.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

    function run() {
        describe( "LDEV-5618 classic scheduler.xml import", function() {

            beforeEach( function() {
                variables.instances = [];
                variables.deployXml = getPageContext().getConfig().getDeployDirectory().getReal( "scheduler.xml" );
                variables.failedXml = variables.deployXml & ".failed";
                variables.hadDeployXml = fileExists( variables.deployXml );
                variables.hadFailedXml = fileExists( variables.failedXml );
            } );
            afterEach( function() {
                loop array=variables.instances item="local.q" {
                    try { q.stop(); } catch ( any e ) {}
                }
                if ( !variables.hadDeployXml && fileExists( variables.deployXml ) ) fileDelete( variables.deployXml );
                if ( !variables.hadFailedXml && fileExists( variables.failedXml ) ) fileDelete( variables.failedXml );
            } );

            it( "translates daily, interval, paused, omitted hidden, and hidden=true tasks from scheduler.xml", function() {
                var xml = '<?xml version="1.0" encoding="UTF-8"?>' &
                    '<schedule>' &
                    '  <task name="Daily Report" url="https://example.com/daily.cfm" interval="daily" startDate="{d ''2099-01-01''}" startTime="{t ''08:30:00''}" endDate="{d ''2099-12-31''}" paused="true" hidden="false"/>' &
                    '  <task name="Every 5 Min" url="https://example.com/ping.cfm" interval="300" startDate="{d ''2099-01-01''}" startTime="{t ''00:00:00''}" paused="false"/>' &
                    '  <task name="Hidden Task" url="https://example.com/hidden.cfm" interval="daily" paused="false" hidden="true"/>' &
                    '</schedule>';

                var jobs = org.lucee.extension.quartz.ClassicMigrator::translateXmlToJobs( xml );
                expect( jobs.len() ).toBe( 2, "hidden=true task should be skipped; omitted hidden should be imported" );

                expect( jobs[ 1 ].label ).toBe( "Daily Report" );
                expect( jobs[ 1 ].slug ).toBe( "daily-report" );
                expect( jobs[ 1 ].url ).toBe( "https://example.com/daily.cfm" );
                expect( jobs[ 1 ].pause ).toBeTrue();
                expect( jobs[ 1 ].cron ).toBe( "0 30 8 * * ? *" );

                expect( jobs[ 2 ].label ).toBe( "Every 5 Min" );
                expect( jobs[ 2 ].slug ).toBe( "every-5-min" );
                expect( jobs[ 2 ].interval ).toBe( 300 );
                expect( jobs[ 2 ].pause ).toBeFalse();
            } );

            it( "imports scheduler.xml dropped into the deploy folder and deletes the file when all tasks succeed", function() {
                if ( variables.hadDeployXml ) skip( "a scheduler.xml already exists in deploy/" );

                var q = startScheduler();
                var xml = '<?xml version="1.0" encoding="UTF-8"?>' &
                    '<schedule>' &
                    '  <task name="Deployed Classic Task" url="https://example.com/classic.cfm" interval="daily" startDate="{d ''2099-01-01''}" startTime="{t ''06:00:00''}" paused="true"/>' &
                    '</schedule>';
                fileWrite( variables.deployXml, xml );
                waitUntilProcessed();

                expect( fileExists( variables.deployXml ) ).toBeFalse( "deploy/scheduler.xml must be deleted after clean import" );
                expect( fileExists( variables.failedXml ) ).toBeFalse( "no .failed file should be created on success" );
                expect( q.getState() ).toBe( "running" );
                expect( getJobNames( q ) ).toInclude( "deployed-classic-task" );
            } );

            it( "renames truncated scheduler.xml to scheduler.xml.failed instead of deleting it", function() {
                if ( variables.hadDeployXml || variables.hadFailedXml ) skip( "scheduler.xml or .failed already exists in deploy/" );

                var q = startScheduler();
                var truncated = '<?xml version="1.0" encoding="UTF-8"?><schedule><task name="Cut Off" url="https://example.com/cut.cfm"';
                fileWrite( variables.deployXml, truncated );
                waitUntilProcessed();

                expect( fileExists( variables.deployXml ) ).toBeFalse( "original scheduler.xml must be moved out of the way" );
                expect( fileExists( variables.failedXml ) ).toBeTrue( "truncated scheduler.xml must be preserved as scheduler.xml.failed" );
                expect( fileRead( variables.failedXml ) ).toBe( truncated );
                expect( q.getState() ).toBe( "running" );
            } );

            it( "imports remaining valid tasks when one task fails and renames scheduler.xml to scheduler.xml.failed", function() {
                if ( variables.hadDeployXml || variables.hadFailedXml ) skip( "scheduler.xml or .failed already exists in deploy/" );

                var q = startScheduler();
                var xml = '<?xml version="1.0" encoding="UTF-8"?>' &
                    '<schedule>' &
                    '  <task name="Good Task One" url="https://example.com/one.cfm" interval="daily" startDate="{d ''2099-01-01''}" startTime="{t ''06:00:00''}" paused="true"/>' &
                    '  <task name="Bad Task Zero" url="https://example.com/bad.cfm" interval="0" startDate="{d ''2099-01-01''}" startTime="{t ''06:00:00''}" paused="true"/>' &
                    '  <task name="Good Task Three" url="https://example.com/three.cfm" interval="daily" startDate="{d ''2099-01-01''}" startTime="{t ''07:00:00''}" paused="true"/>' &
                    '</schedule>';
                fileWrite( variables.deployXml, xml );
                waitUntilProcessed();

                expect( fileExists( variables.deployXml ) ).toBeFalse( "original scheduler.xml must be moved out of the way" );
                expect( fileExists( variables.failedXml ) ).toBeTrue( "partially failed scheduler.xml must be preserved as scheduler.xml.failed" );
                expect( q.getState() ).toBe( "running" );

                var slugs = getJobNames( q );
                expect( slugs ).toInclude( "good-task-one" );
                expect( slugs ).toInclude( "good-task-three" );
                expect( slugs ).notToInclude( "bad-task-zero" );
            } );
        } );
    }

    private function startScheduler() {
        var path = getTempDirectory() & "quartz-ldev5618-" & createUniqueId() & ".json";
        fileWrite( path, serializeJSON( { "jobs": [], "listeners": [], "store": {} } ) );
        var q = new org.lucee.extension.quartz.Quartz( path );
        q.start();
        arrayAppend( variables.instances, q );
        return q;
    }

    private array function getJobNames( required any q ) {
        var slugs = [];
        loop array=arguments.q.getJobs() item="local.job" {
            arrayAppend( slugs, job.getKey().getName() );
        }
        return slugs;
    }

    private void function waitUntilProcessed() {
        var end = getTickCount() + 25000;
        while ( fileExists( variables.deployXml ) && getTickCount() < end ) sleep( 500 );
    }
}
