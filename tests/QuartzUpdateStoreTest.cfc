/**
 * Regression test for LDEV-5300: sendMessageInstance(action="updatestore") must refresh
 * variables.config from variables.configUntranslated before restarting the scheduler so
 * the new store configuration takes effect immediately without a second restart.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

    function run() {
        describe( "updatestore refreshes resolved config before restart (LDEV-5300)", function() {

            beforeEach( function() { variables.instances = []; } );
            afterEach( function() { stopAll(); } );

            it( "applies updated store config to variables.config on sendMessageInstance(updatestore)", function() {
                var path = getTempDirectory() & "quartz-ldev5300-" & createUniqueId() & ".json";
                fileWrite( path, serializeJSON( { "jobs": [], "listeners": [], "store": {} } ) );
                var q = new org.lucee.extension.quartz.Quartz( path );
                q.start();
                arrayAppend( variables.instances, q );

                expect( q.getMetadataAsStruct().jobStoreType ).toBe( "Memory" );
                expect( structCount( q.getConfig().store ?: {} ) ).toBe( 0 );

                // update store config (without switching to an external DB/Redis backend)
                q.sendMessageInstance( {
                    "action": "updatestore",
                    "store": serializeJSON( { "marker": "ldev-5300" } )
                } );

                expect( q.getState() ).toBe( "running" );
                expect( q.getConfig().store.marker ?: "" ).toBe( "ldev-5300", "variables.config.store was stale after updatestore" );
                expect( deserializeJSON( fileRead( path ) ).store.marker ?: "" ).toBe( "ldev-5300" );

                // clear back to empty store
                q.sendMessageInstance( {
                    "action": "updatestore",
                    "store": "{}"
                } );

                expect( q.getState() ).toBe( "running" );
                expect( structCount( q.getConfig().store ?: {} ) ).toBe( 0 );
                expect( q.getMetadataAsStruct().jobStoreType ).toBe( "Memory" );
            } );
        } );
    }

    private void function stopAll() {
        loop array=variables.instances ?: [] item="local.q" {
            try { q.stop(); } catch ( any e ) {}
        }
        variables.instances = [];
    }
}
