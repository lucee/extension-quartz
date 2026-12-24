/**
 * Tests for LDEV-5618: importing classic Lucee scheduler.xml tasks via ClassicMigrator and the deploy folder.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

    function run() {
        describe( "LDEV-5618 classic scheduler.xml import", function() {

            beforeEach( function() {
                variables.instances = [];
                variables.deployXml = getPageContext().getConfig().getDeployDirectory().getReal( "scheduler.xml" );
                variables.hadDeployXml = fileExists( variables.deployXml );
            } );
            afterEach( function() {
                loop array=variables.instances item="local.q" {
                    try { q.stop(); } catch ( any e ) {}
                }
                if ( !variables.hadDeployXml && fileExists( variables.deployXml ) ) fileDelete( variables.deployXml );
            } );

            it( "translates daily, weekly, interval, paused, and hidden tasks from scheduler.xml", function() {
                var xml = '<?xml version="1.0" encoding="UTF-8"?>' &
                    '<schedule>' &
                    '  <task name="Daily Report" url="https://example.com/daily.cfm" interval="daily" startDate="{d ''2099-01-01''}" startTime="{t ''08:30:00''}" endDate="{d ''2099-12-31''}" paused="true" hidden="false"/>' &
                    '  <task name="Every 5 Min" url="https://example.com/ping.cfm" interval="300" startDate="{d ''2099-01-01''}" startTime="{t ''00:00:00''}" paused="false" hidden="false"/>' &
                    '  <task name="Hidden Task" url="https://example.com/hidden.cfm" interval="daily" paused="false" hidden="true"/>' &
                    '</schedule>';

                var jobs = org.lucee.extension.quartz.ClassicMigrator::translateXmlToJobs( xml );
                expect( jobs.len() ).toBe( 2, "hidden task should be skipped" );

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

            it( "imports scheduler.xml dropped into the deploy folder and consumes the file", function() {
                if ( variables.hadDeployXml ) skip( "a scheduler.xml already exists in deploy/" );

                var path = getTempDirectory() & "quartz-ldev5618-" & createUniqueId() & ".json";
                fileWrite( path, serializeJSON( { "jobs": [], "listeners": [], "store": {} } ) );
                var q = new org.lucee.extension.quartz.Quartz( path );
                q.start();
                arrayAppend( variables.instances, q );

                var xml = '<?xml version="1.0" encoding="UTF-8"?>' &
                    '<schedule>' &
                    '  <task name="Deployed Classic Task" url="https://example.com/classic.cfm" interval="daily" startDate="{d ''2099-01-01''}" startTime="{t ''06:00:00''}" paused="true" hidden="false"/>' &
                    '</schedule>';
                fileWrite( variables.deployXml, xml );

                var end = getTickCount() + 25000;
                while ( fileExists( variables.deployXml ) && getTickCount() < end ) sleep( 500 );

                expect( fileExists( variables.deployXml ) ).toBeFalse( "deploy/scheduler.xml must be consumed after import" );
                expect( q.getState() ).toBe( "running" );

                var slugs = [];
                loop array=q.getJobs() item="local.job" {
                    arrayAppend( slugs, job.getKey().getName() );
                }
                expect( slugs ).toInclude( "deployed-classic-task" );
            } );
        } );
    }
}
