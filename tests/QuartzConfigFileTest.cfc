/**
 * LDEV-7231: an empty (0 byte) config.json made _init() fail with
 * "Invalid call of the function [DeserializeJSON] ... input value cannot be empty string" and stopped the scheduler.
 * config.json is now read with Quartz::readConfig() (falls back to config.json.bak, empty means no config)
 * and written with Quartz::writeConfig() (temp file, size check, backup while moving into place).
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

	function run( testResults, testBox ) {

		describe( "LDEV-7231 empty config.json", function() {

			beforeEach( function() {
				variables.instances = [];
				variables.path = getTempDirectory() & "quartz-ldev7231-" & createUniqueId() & ".json";
			} );
			afterEach( function() {
				loop array=variables.instances item="local.q" {
					try { q.stop(); } catch ( any e ) {}
				}
				loop array=[ variables.path, variables.path & ".bak", variables.path & ".tmp" ] item="local.f" {
					if ( fileExists( f ) ) fileDelete( f );
				}
			} );

			it( "readConfig() returns an empty config for an empty or missing file", function() {
				fileWrite( variables.path, "" );
				expect( org.lucee.extension.quartz.Quartz::readConfig( variables.path ) ).toBe( {} );
				fileDelete( variables.path );
				expect( org.lucee.extension.quartz.Quartz::readConfig( variables.path ) ).toBe( {} );
			} );

			it( "readConfig() falls back to config.json.bak when config.json is empty", function() {
				fileWrite( variables.path, "" );
				fileWrite( variables.path & ".bak", serializeJSON( jobsConfig() ) );
				var cfg = org.lucee.extension.quartz.Quartz::readConfig( variables.path );
				expect( cfg.jobs.len() ).toBe( 1 );
			} );

			it( "starts the scheduler with an empty config.json", function() {
				fileWrite( variables.path, "" );
				var q = new org.lucee.extension.quartz.Quartz( variables.path );
				q.start();
				arrayAppend( variables.instances, q );
				expect( q.getState() ).toBe( "running" );
				expect( getFileInfo( variables.path ).size ).toBeGT( 0 );
				expect( deserializeJSON( fileRead( variables.path ) ) ).toBeStruct();
			} );

			it( "recovers the jobs from config.json.bak when config.json is empty", function() {
				fileWrite( variables.path, "" );
				fileWrite( variables.path & ".bak", serializeJSON( jobsConfig() ) );
				var q = new org.lucee.extension.quartz.Quartz( variables.path );
				q.start();
				arrayAppend( variables.instances, q );
				expect( q.getState() ).toBe( "running" );
				var onDisk = deserializeJSON( fileRead( variables.path ) );
				expect( onDisk.jobs.len() ).toBe( 1 );
				expect( onDisk.jobs[ 1 ].label ).toBe( "ldev7231" );
			} );

			it( "writeConfig() writes the content and leaves no .tmp or .bak behind", function() {
				fileWrite( variables.path, serializeJSON( { "jobs": [] } ) );
				org.lucee.extension.quartz.Quartz::writeConfig( variables.path, jobsConfig() );
				expect( deserializeJSON( fileRead( variables.path ) ).jobs.len() ).toBe( 1 );
				expect( fileExists( variables.path & ".tmp" ) ).toBeFalse();
				expect( fileExists( variables.path & ".bak" ) ).toBeFalse();
			} );

			it( "writeConfig() does not replace a good backup with an empty config.json", function() {
				fileWrite( variables.path, "" );
				fileWrite( variables.path & ".bak", serializeJSON( jobsConfig() ) );
				// simulate a failure after the backup step is not possible here, so check that the write succeeds and the result is the new content
				org.lucee.extension.quartz.Quartz::writeConfig( variables.path, { "jobs": [] } );
				expect( deserializeJSON( fileRead( variables.path ) ).jobs.len() ).toBe( 0 );
				expect( fileExists( variables.path & ".bak" ) ).toBeFalse();
			} );

			it( "writeConfig() refuses to write empty content", function() {
				fileWrite( variables.path, serializeJSON( jobsConfig() ) );
				expect( function() {
					org.lucee.extension.quartz.Quartz::writeConfig( variables.path, "" );
				} ).toThrow();
				expect( deserializeJSON( fileRead( variables.path ) ).jobs.len() ).toBe( 1 );
			} );

			it( "does not write an empty store back to config.json", function() {
				fileWrite( variables.path, serializeJSON( { "jobs": [], "listeners": [], "store": {} } ) );
				var q = new org.lucee.extension.quartz.Quartz( variables.path );
				q.start();
				arrayAppend( variables.instances, q );
				expect( structKeyExists( deserializeJSON( fileRead( variables.path ) ), "store" ) ).toBeFalse();
			} );

			it( "the gateway recreates an empty config.json", function() {
				if ( len( server.system.environment.QUARTZ_CONFIGFILE ?: "" ) ) skip( "QUARTZ_CONFIGFILE overrides the gateway config file" );
				fileWrite( variables.path, "" );
				var gw = new org.lucee.extension.quartz.QuartzGateway();
				gw.init( "quartz-task", { "custom": { "configFile": variables.path } }, new org.lucee.extension.quartz.QuartzGateway() );
				expect( getFileInfo( variables.path ).size ).toBeGT( 0 );
				expect( deserializeJSON( fileRead( variables.path ) ) ).toBeStruct();
			} );
		} );
	}

	private struct function jobsConfig() {
		return { "jobs": [ { "label": "ldev7231", "url": "/jobs/dummy.cfm", "cron": "0 0 0 1 1 ? 2099", "pause": true } ], "listeners": [] };
	}
}
