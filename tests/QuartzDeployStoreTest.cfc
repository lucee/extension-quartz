/**
 * LDEV-7225: a config.quartz in deploy/ whose "store" is not a struct must not stop the scheduler for good.
 * The invalid store is ignored with a warning, the file is consumed, and the scheduler keeps running.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

	function run( testResults, testBox ) {

		describe( "LDEV-7225 invalid store in config.quartz", function() {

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

			it( "ignores an empty string store, consumes config.quartz and keeps running", function() {
				checkInvalidStore( "" );
			} );

			it( "ignores an array store, consumes config.quartz and keeps running", function() {
				checkInvalidStore( [ "jdbc" ] );
			} );

			it( "still applies a valid store struct from config.quartz", function() {
				var q = startScheduler();
				deploy( { "store": {} } );
				waitUntilConsumed();
				sleep( 2000 );
				expect( fileExists( variables.deployFile ) ).toBeFalse( "config.quartz must be consumed" );
				expect( q.getState() ).toBe( "running" );
			} );

			it( "rejects an invalid store sent with action=updatestore before stopping the scheduler", function() {
				var q = startScheduler();
				expect( function() {
					q.sendMessageInstance( { "action": "updatestore", "store": "\"\"" } );
				} ).toThrow();
				expect( q.getState() ).toBe( "running" );
				expect( function() {
					q.sendMessageInstance( { "action": "updatestore", "store": "not json" } );
				} ).toThrow();
				expect( q.getState() ).toBe( "running" );
			} );

			it( "validateStore() accepts a struct and rejects everything else", function() {
				expect( org.lucee.extension.quartz.Quartz::validateStore( '{"type":"redis"}' ) ).toBe( { "type": "redis" } );
				loop array=[ '""', '[]', 'not json', '1' ] item="local.bad" {
					expect( function() { org.lucee.extension.quartz.Quartz::validateStore( bad ); } ).toThrow( message="store need to be a struct" );
				}
			} );
		} );
	}

	private void function checkInvalidStore( required any store ) {
		if ( variables.hadDeployFile ) skip( "a config.quartz already exists in deploy/" );
		var q = startScheduler();
		deploy( { "jobs": [ { "label": "deployed-with-bad-store", "component": "org.lucee.extension.quartz.example.SimpleJobExample", "cron": "0 0 0 1 1 ? 2099", "pause": true } ], "store": arguments.store } );
		waitUntilConsumed();
		sleep( 2000 );
		expect( fileExists( variables.deployFile ) ).toBeFalse( "config.quartz must be consumed" );
		expect( q.getState() ).toBe( "running" );
		var labels = [];
		loop array=q.getJobs() item="local.job" {
			arrayAppend( labels, job.getJobDataMap()[ "label" ] ?: "" );
		}
		expect( labels ).toInclude( "deployed-with-bad-store", "jobs from the same config.quartz must still be added" );
		// the store stays the default one
		expect( deserializeJSON( fileRead( q.getConfigFile() ) ).store ?: {} ).toBe( {} );

		// a restart must not stop it again
		q.stop();
		q.start();
		sleep( 11000 );
		expect( q.getState() ).toBe( "running" );
	}

	private function startScheduler() {
		var path = getTempDirectory() & "quartz-deploy-store-" & createUniqueId() & ".json";
		fileWrite( path, serializeJSON( { "jobs": [], "listener": [], "store": {} } ) );
		var q = new org.lucee.extension.quartz.Quartz( path );
		q.start();
		arrayAppend( variables.instances, q );
		return q;
	}

	private void function deploy( required struct data ) {
		if ( variables.hadDeployFile ) skip( "a config.quartz already exists in deploy/" );
		fileWrite( variables.deployFile, serializeJSON( arguments.data ) );
	}

	// the watcher checks deploy/ every 10 seconds
	private void function waitUntilConsumed() {
		var end = getTickCount() + 25000;
		while ( fileExists( variables.deployFile ) && getTickCount() < end ) sleep( 500 );
	}
}
