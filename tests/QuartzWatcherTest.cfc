/**
 * LDEV-7227: every restart of the same scheduler instance left the old deploy watcher thread running
 * next to the new one, so several watchers handled the same config.quartz.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

	function run( testResults, testBox ) {

		describe( "LDEV-7227 deploy watcher", function() {

			beforeEach( function() {
				variables.instances = [];
				variables.deployFile = getPageContext().getConfig().getDeployDirectory().getReal( "config.quartz" );
				variables.hadDeployFile = fileExists( variables.deployFile );
			} );
			afterEach( function() {
				loop array=variables.instances item="local.q" {
					try { q.stop(); } catch ( any e ) {}
				}
				if ( !variables.hadDeployFile && fileExists( variables.deployFile ) ) fileDelete( variables.deployFile );
			} );

			it( "only one watcher is active after several restarts", function() {
				var q = startScheduler();
				loop times=3 {
					sleep( 500 ); // the watcher must have done its first check, otherwise it sees the stop and ends
					q.restart();
				}
				expect( countActiveWatchers( q ) ).toBe( 1 );
				expect( q.getState() ).toBe( "running" );
			} );

			it( "only one watcher is active after a store change through config.quartz", function() {
				if ( variables.hadDeployFile ) skip( "a config.quartz already exists in deploy/" );
				var q = startScheduler();
				fileWrite( variables.deployFile, serializeJSON( { "store": {} } ) );
				// the watcher checks deploy/ every 10 seconds
				var end = getTickCount() + 25000;
				while ( fileExists( variables.deployFile ) && getTickCount() < end ) sleep( 200 );
				expect( fileExists( variables.deployFile ) ).toBeFalse( "config.quartz must be consumed" );
				sleep( 2000 );
				expect( countActiveWatchers( q ) ).toBe( 1 );
				expect( q.getState() ).toBe( "running" );
			} );
		} );
	}

	// a bit longer than the check interval of 10 seconds, so every active watcher checks at least once
	private numeric function countActiveWatchers( required any q ) {
		sleep( 500 );
		q.resetStateCallers();
		sleep( 10500 );
		return q.countStateCallers();
	}

	private function startScheduler() {
		var path = getTempDirectory() & "quartz-watcher-" & createUniqueId() & ".json";
		fileWrite( path, serializeJSON( { "jobs": [], "listener": [], "store": {} } ) );
		var q = new QuartzWatcherProxy( path );
		q.start();
		arrayAppend( variables.instances, q );
		return q;
	}
}
