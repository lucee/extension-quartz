<!--- LDEV-7023: included from a function of LDEV7023.cfc, so the custom tag sees that function as its caller --->
<cfimport taglib="tags" prefix="ldev7023">
<cfloop array="#arguments.names#" item="local.ldev7023Name"><ldev7023:setvar name="#local.ldev7023Name#" value="#arguments.value#"></cfloop>
