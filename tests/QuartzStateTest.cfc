/**
 * LDEV-7224: sendGatewayMessage({"action":"state"}) goes to Quartz::sendMessageStatic() while the gateway
 * has no scheduler instance (starting, stopped). It must answer "stopped", like QuartzGateway.getState().
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

	function run( testResults, testBox ) {

		describe( "LDEV-7224 state without a scheduler instance", function() {

			it( "Quartz::sendMessageStatic() returns 'stopped' for action=state", function() {
				var path = tmpConfig();
				try {
					expect( org.lucee.extension.quartz.Quartz::sendMessageStatic( path, { "action": "state" } ) ).toBe( "stopped" );
				}
				finally {
					if ( fileExists( path ) ) fileDelete( path );
				}
			} );

			it( "the gateway returns 'stopped' for action=state when it has no instance", function() {
				var gw = new org.lucee.extension.quartz.QuartzGateway();
				expect( gw.getState() ).toBe( "stopped" );
				expect( gw.sendMessage( { "action": "state" } ) ).toBe( "stopped" );
			} );

			it( "the gateway returns the state of its running instance for action=state", function() {
				var gw = new org.lucee.extension.quartz.QuartzGateway();
				var path = tmpConfig();
				gw.init( "quartz-task", { "custom": { "configFile": path } }, new org.lucee.extension.quartz.QuartzGateway() );
				try {
					gw.start();
					expect( gw.sendMessage( { "action": "state" } ) ).toBe( "running" );
				}
				finally {
					try { gw.stop(); } catch ( any e ) {}
				}
				try {
					expect( gw.sendMessage( { "action": "state" } ) ).toBe( "stopped" );
				}
				finally {
					if ( fileExists( path ) ) fileDelete( path );
				}
			} );

			it( "keeps the other static actions unchanged", function() {
				var path = tmpConfig();
				try {
					expect( deserializeJSON( org.lucee.extension.quartz.Quartz::sendMessageStatic( path, { "action": "store" } ) ) ).toBeStruct();
					expect( org.lucee.extension.quartz.Quartz::sendMessageStatic( path, { "action": "unknown-action" } ) ).toBe( "" );
				}
				finally {
					if ( fileExists( path ) ) fileDelete( path );
				}
			} );
		} );
	}

	private string function tmpConfig() {
		var path = getTempDirectory() & "quartz-state-" & createUniqueId() & ".json";
		fileWrite( path, serializeJSON( { "jobs": [], "listener": [], "store": {} } ) );
		return path;
	}
}
