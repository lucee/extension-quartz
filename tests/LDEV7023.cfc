/**
 * LDEV-7023: cfschedule action="list" wrote a dotted result name (result="local.tasks") as a literal key named
 * "local.tasks" and ignored the attribute returnVariable. The tag now resolves the name in the caller
 * (QuartzUtil::setCallerVariable) and accepts returnVariable as alias of result, like the classic cfschedule.
 */
component extends="org.lucee.cfml.test.LuceeTestCase" labels="quartz" {

	function run( testResults, testBox ) {
		describe( "LDEV-7023 QuartzUtil::setCallerVariable", function() {

			it( "sets a plain name as is", function() {
				var target = {};
				org.lucee.extension.quartz.QuartzUtil::setCallerVariable( target, "tasks", 1 );
				expect( target.tasks ).toBe( 1 );
			} );

			it( "resolves a dotted name and creates the missing structs", function() {
				var target = {};
				org.lucee.extension.quartz.QuartzUtil::setCallerVariable( target, "local.tasks", 1 );
				expect( structKeyExists( target, "local.tasks" ) ).toBeFalse( "dotted name written as a literal key" );
				expect( target.local.tasks ).toBe( 1 );
			} );

			it( "keeps the other keys of an existing struct", function() {
				var target = { "a": { "keep": 1 } };
				org.lucee.extension.quartz.QuartzUtil::setCallerVariable( target, "a.b.c", 2 );
				expect( target.a.keep ).toBe( 1 );
				expect( target.a.b.c ).toBe( 2 );
			} );

			it( "throws on an empty part in a dotted name", function() {
				var target = {};
				expect( function() {
					org.lucee.extension.quartz.QuartzUtil::setCallerVariable( target, "a..b", 1 );
				} ).toThrow( "Schedule.InvalidAttribute" );
				expect( function() {
					org.lucee.extension.quartz.QuartzUtil::setCallerVariable( target, "a.", 1 );
				} ).toThrow( "Schedule.InvalidAttribute" );
				expect( structKeyExists( target, "a" ) ).toBeFalse( "nothing set for an invalid name" );
			} );

			it( "throws when a part of the name is not a struct", function() {
				var target = { "a": "string" };
				expect( function() {
					org.lucee.extension.quartz.QuartzUtil::setCallerVariable( target, "a.b", 1 );
				} ).toThrow( "Schedule.InvalidAttribute" );
			} );

			it( "resolves local, variables and request against the caller of a CFC based tag", function() {
				var qry = queryNew( "task" );
				var r = viaCaller( [ "local.tasks", "variables.ldev7023Tasks", "request.ldev7023.tasks", "local.existing.deep" ], qry );
				try {
					expect( structKeyExists( variables, "local.tasks" ) ).toBeFalse( "dotted name written as a literal key" );
					expect( isQuery( r.tasks ?: "" ) ).toBeTrue( "local.tasks not set in the calling function" );
					expect( isQuery( variables.ldev7023Tasks ?: "" ) ).toBeTrue( "variables.ldev7023Tasks not set" );
					expect( isQuery( request.ldev7023.tasks ?: "" ) ).toBeTrue( "request.ldev7023.tasks not set" );
					expect( r.existing.keep ).toBe( 1 );
					expect( isQuery( r.existing.deep ?: "" ) ).toBeTrue( "local.existing.deep not set" );
				}
				finally {
					structDelete( variables, "ldev7023Tasks", false );
					structDelete( request, "ldev7023", false );
				}
			} );
		} );

		// the logic doList() uses to pick the variable name, runs without a quartz-task gateway
		describe( "LDEV-7023 QuartzUtil::resolveResultName", function() {

			it( "returnVariable wins over result", function() {
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( { returnVariable: "rv", result: "res" } ) ).toBe( "rv" );
			} );

			it( "uses result when returnVariable is not set", function() {
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( { result: "local.tasks" } ) ).toBe( "local.tasks" );
			} );

			it( "uses result when returnVariable is blank", function() {
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( { returnVariable: "  ", result: "res" } ) ).toBe( "res" );
			} );

			it( "falls back to cfschedule when both are missing or blank", function() {
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( {} ) ).toBe( "cfschedule" );
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( { result: "" } ) ).toBe( "cfschedule" );
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( { returnVariable: " ", result: " " } ) ).toBe( "cfschedule" );
			} );

			it( "trims whitespace", function() {
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( { returnVariable: " rv " } ) ).toBe( "rv" );
				expect( org.lucee.extension.quartz.QuartzUtil::resolveResultName( { result: " local.tasks " } ) ).toBe( "local.tasks" );
			} );

			it( "sets a plain returnVariable (rv) in the caller", function() {
				var target = {};
				var name = org.lucee.extension.quartz.QuartzUtil::resolveResultName( { returnVariable: "rv", result: "cfschedule" } );
				org.lucee.extension.quartz.QuartzUtil::setCallerVariable( target, name, queryNew( "task" ) );
				expect( isQuery( target.rv ?: "" ) ).toBeTrue( "rv not set" );
				expect( structKeyExists( target, "cfschedule" ) ).toBeFalse( "result default used instead of returnVariable" );
			} );
		} );

		describe( title="LDEV-7023 cfschedule action=list", skip=!schedulerRunning(), body=function() {

			it( "resolves a dotted result name in the caller", function() {
				schedule action="list" result="local.tasks";
				expect( structKeyExists( variables, "local.tasks" ) ).toBeFalse( "dotted name written as a literal key" );
				expect( isQuery( local.tasks ?: "" ) ).toBeTrue();
			} );

			it( "accepts returnVariable", function() {
				schedule action="list" returnVariable="local.rv";
				expect( isQuery( local.rv ?: "" ) ).toBeTrue();
			} );

			it( "accepts a plain returnVariable", function() {
				schedule action="list" returnVariable="rv";
				expect( isQuery( variables.rv ?: local.rv ?: "" ) ).toBeTrue();
			} );
		} );
	}

	// includes a template that calls a CFC based custom tag, so this function is the caller of the tag
	private struct function viaCaller( required array names, required any value ) {
		local.existing = { "keep": 1 };
		include "LDEV7023/caller.cfm";
		return local;
	}

	private boolean function schedulerRunning() {
		try {
			org.lucee.extension.quartz.Quartz::getInstance();
			return true;
		}
		catch ( any e ) {
			return false;
		}
	}
}
