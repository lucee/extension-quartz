/**
 * LDEV-7233: a job whose JobDetail is in the store without a trigger is scheduled again on start and on
 * loadConfig(), and sync() keeps it in the config file. Needs REDIS_SERVER (and optionally REDIS_PORT).
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

	function run( testResults, testBox ) {
		describe( "LDEV-7233 jobs without a trigger", function() {
			beforeEach( function() { variables.instances = []; } );
			afterEach( function() { for ( var q in variables.instances ) { try { q.stop(); } catch ( any e ) {} } } );

			it( title="repairs the job on start", skip=!hasRedis(), body=function() {
				for ( var primary in [ "store", "file" ] ) {
					var q = startScheduler( primary );
					orphan( q, "b" );
					q.stop();
					var q2 = boot( q.getConfigFile() );
					expect( q2.getTriggers().len() ).toBe( 2, "primary " & primary );
					expect( arrayLen( deserializeJSON( fileRead( q2.getConfigFile() ) ).jobs ) ).toBe( 2, "primary " & primary );
					q2.stop();
				}
			} );

			it( title="repairs the job on loadConfig() with an unchanged config", skip=!hasRedis(), body=function() {
				for ( var primary in [ "store", "file" ] ) {
					var q = startScheduler( primary );
					orphan( q, "b" );
					q.loadConfig();
					expect( q.getTriggers().len() ).toBe( 2, "primary " & primary );
					q.stop();
				}
			} );

			it( title="schedules a trigger without a state again and keeps a paused job paused", skip=!hasRedis(), body=function() {
				for ( var primary in [ "store", "file" ] ) {
					var q = startScheduler( primary );
					q.pauseJob( "b", "cfm" );
					var a = dropState( q, "a" );
					var b = dropState( q, "b" );
					q.loadConfig();
					expect( q.getJobStore().getTriggerState( a ).name() ).toBe( "NORMAL", "primary " & primary );
					expect( q.getJobStore().getTriggerState( b ).name() ).toBe( "PAUSED", "primary " & primary );
					q.stop();
				}
			} );

			it( title="does not add a job again that was removed from the store", skip=!hasRedis(), body=function() {
				var q = startScheduler( "store" );
				for ( var t in q.getTriggers() ) {
					if ( t.getJobKey().getName() == "b" ) q.getJobStore().removeJob( t.getJobKey() );
				}
				q.loadConfig();
				expect( q.getJobs().len() ).toBe( 1 );
			} );

			it( title="tells apart job names that differ only in case", skip=!hasRedis(), body=function() {
				var q = startScheduler( "store", [
					{ "label": "upper", "url": "/A.cfm", "cron": "0 0 0 1 1 ? 2099" },
					{ "label": "lower", "url": "/a.cfm", "cron": "0 0 0 1 1 ? 2099" }
				] );
				expect( arrayLen( deserializeJSON( fileRead( q.getConfigFile() ) ).jobs ) ).toBe( 2 );
				orphan( q, "/a.cfm" );
				q.pauseJob( "/A.cfm", "cfm" ); // sync()
				expect( arrayLen( deserializeJSON( fileRead( q.getConfigFile() ) ).jobs ) ).toBe( 2 );
				q.loadConfig();
				expect( q.getTriggers().len() ).toBe( 2 );
				// the pause of /A.cfm must not be applied to /a.cfm
				for ( var t in q.getTriggers() ) {
					var expected = compare( t.getJobKey().getName(), "/A.cfm" ) == 0 ? "PAUSED" : "NORMAL";
					expect( q.getJobStore().getTriggerState( t.getKey() ).name() ).toBe( expected );
				}
			} );

			it( "does not let a failing job hide a store error", function() {
				var path = getTempDirectory() & "quartz-7233-" & createUniqueId() & ".json";
				fileWrite( path, serializeJSON( { "jobs": [ { "label": "fail", "slug": "fail", "component": "org.lucee.extension.quartz.example.DoesNotExist", "cron": "0 0 0 1 1 ? 2099" } ] } ) );
				var q = new QuartzErrorProxy( path );
				arrayAppend( variables.instances, q );
				q.start();
				var probe = new QuartzErrorProbe( q.getJobStore(), "scheduler" );
				q.attachListener( probe );

				q.triggerJob( "fail", "cfm" );
				var waited = 0;
				while ( probe.getSeen() == 0 && waited < 10000 ) { sleep( 100 ); waited += 100; }
				expect( probe.getSeen() ).toBeGT( 0, "Quartz did not report the failing job" );
				expect( arrayLen( probe.getLogged() ) ).toBe( 0 );

				probe.schedulerError( "An error occurred while scanning for the next triggers to fire.", createObject( "java", "java.lang.RuntimeException" ).init( "store down" ) );
				probe.schedulerError( "again", createObject( "java", "java.lang.RuntimeException" ).init( "store down" ) );
				expect( arrayLen( probe.getLogged() ) ).toBe( 1 );
				expect( probe.getLogged()[ 1 ] ).toInclude( "store down" );
			} );

			it( title="keeps the job in the config file when sync() runs", skip=!hasRedis(), body=function() {
				var q = startScheduler( "store" );
				orphan( q, "b" );
				q.pauseJob( "a", "cfm" );
				expect( arrayLen( deserializeJSON( fileRead( q.getConfigFile() ) ).jobs ) ).toBe( 2 );
				q.deleteJob( "b", "cfm" );
				expect( arrayLen( deserializeJSON( fileRead( q.getConfigFile() ) ).jobs ) ).toBe( 1 );
			} );
		} );
	}

	private boolean function hasRedis() { return len( server.system.environment.REDIS_SERVER ?: "" ) > 0; }

	private function startScheduler( required string primary, array jobs ) {
		var path = getTempDirectory() & "quartz-7233-" & createUniqueId() & ".json";
		fileWrite( path, serializeJSON( {
			"primary": arguments.primary,
			"jobs": arguments.jobs ?: [
				{ "label": "a", "slug": "a", "url": "/never.cfm", "cron": "0 0 0 1 1 ? 2099" },
				{ "label": "b", "slug": "b", "url": "/never.cfm", "cron": "0 0 0 1 1 ? 2099" }
			],
			"store": { "type": "redis", "host": server.system.environment.REDIS_SERVER, "port": val( server.system.environment.REDIS_PORT ?: 6379 ), "keyPrefix": "QU" & createUniqueId() & "_" }
		} ) );
		return boot( path );
	}

	private function boot( required string path ) {
		var q = new org.lucee.extension.quartz.Quartz( arguments.path );
		arrayAppend( variables.instances, q );
		q.start();
		return q;
	}

	// remove the trigger from its state set in Redis, the trigger itself stays
	private function dropState( required any q, required string slug ) {
		var store = arguments.q.getJobStore();
		var prefix = arguments.q.getConfig().store.keyPrefix;
		var cls = store.getClass().getClassLoader().loadClass( "redis.clients.jedis.Jedis" );
		var jedis = cls.getConstructor( [ createObject( "java", "java.lang.String" ).getClass(), createObject( "java", "java.lang.Integer" ).TYPE ] )
			.newInstance( [ server.system.environment.REDIS_SERVER, javaCast( "int", server.system.environment.REDIS_PORT ?: 6379 ) ] );
		try {
			for ( var t in arguments.q.getTriggers() ) {
				if ( t.getJobKey().getName() != arguments.slug ) continue;
				var member = prefix & "trigger:" & t.getKey().getGroup() & ":" & t.getKey().getName();
				jedis.zrem( prefix & "waiting_triggers", [ member ] );
				jedis.zrem( prefix & "paused_triggers", [ member ] );
				expect( store.getTriggerState( t.getKey() ).name() ).toBe( "NONE" );
				return t.getKey();
			}
		}
		finally {
			jedis.close();
		}
	}

	// remove the trigger and keep the JobDetail
	private void function orphan( required any q, required string slug ) {
		var store = arguments.q.getJobStore();
		for ( var t in arguments.q.getTriggers() ) {
			if ( compare( t.getJobKey().getName(), arguments.slug ) != 0 ) continue;
			var job = store.retrieveJob( t.getJobKey() );
			store.storeJob( job.getJobBuilder().storeDurably( true ).build(), true );
			store.removeTrigger( t.getKey() );
			store.storeJob( job, true );
		}
		expect( arguments.q.getJobs().len() ).toBe( 2 );
		expect( arguments.q.getTriggers().len() ).toBe( 1 );
	}
}
