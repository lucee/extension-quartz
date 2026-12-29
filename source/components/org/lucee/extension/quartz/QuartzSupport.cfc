/**
 * Helper functions that not depend on Quartz at all (static) or only depend on the public interface
 */ 
abstract component {
    
    /**
     * Converts a cron expression into a human-readable format.
     *
     * @cronExpression The cron expression to convert (e.g., "0/5 * 9-17 ? * MON-FRI").
     * @return A human-readable string representing the cron expression (e.g., "Every 5 seconds, every minute, every hour between 9am and 17pm, no specific day of the month, every month, on Monday, Tuesday, Wednesday, Thursday, Friday").
     */
    public static function cronToReadable(cronExpression) {
        // Split the cron expression into its components
        var parts = ListToArray(cronExpression, " ");
        var readable = "";
        
        if (ArrayLen(parts) != 6) {
            return "Invalid cron expression";
        }
        
        // Handle seconds part
        var seconds = parts[1];
        if (seconds == "*") {
            readable &= "Every second";
        } else if (find("*/", seconds)) {
            readable &= "Every " & ListLast(seconds, "/") & " seconds";
        } else {
            readable &= "At second " & seconds;
        }
        readable &= ", ";
        
        // Handle minutes part
        var minutes = parts[2];
        if (minutes == "*") {
            readable &= "every minute";
        } else if (find("*/", minutes)) {
            readable &= "every " & ListLast(minutes, "/") & " minutes";
        } else {
            readable &= "at minute " & minutes;
        }
        readable &= ", ";
        
        // Handle hours part
        var hours = parts[3];
        if (hours == "*") {
            readable &= "every hour";
        } else if (find("-", hours)) {
            readable &= "every hour between " & ListFirst(hours, "-") & "am and " & ListLast(hours, "-") & "pm";
        } else {
            readable &= "at hour " & hours;
        }
        readable &= ", ";
        
        // Handle day of month part
        var dayOfMonth = parts[4];
        if (dayOfMonth == "*") {
            readable &= "every day of the month";
        } else if (dayOfMonth == "?") {
            readable &= "no specific day of the month";
        } else {
            readable &= "on day " & dayOfMonth;
        }
        readable &= ", ";
        
        // Handle month part
        var month = parts[5];
        if (month == "*") {
            readable &= "every month";
        } else {
            readable &= "in month " & month;
        }
        readable &= ", ";
        
        // Handle day of week part
        var dayOfWeek = parts[6];
        if (dayOfWeek == "*") {
            readable &= "every day of the week";
        } else if (dayOfWeek == "?") {
            readable &= "no specific day of the week";
        } else {
            var days = {
                "SUN": "Sunday",
                "MON": "Monday",
                "TUE": "Tuesday",
                "WED": "Wednesday",
                "THU": "Thursday",
                "FRI": "Friday",
                "SAT": "Saturday"
            };
            var readableDays = [];
            for (var day in ListToArray(dayOfWeek, ",")) {
                readableDays.append(days[day]);
            }
            readable &= "on " & ArrayToList(readableDays, ", ");
        }
        
        return readable;
    }

    /**
     * Returns trigger, job and state of all triggers as an array of structs with the keys "trigger", "job" and "state".
     * If the job store can read all of them in one go (RedisJobStore.getAllTriggerDetails()) that is used, because
     * reading them through the scheduler takes several store requests per trigger, which gets slow with a remote
     * store. Otherwise (other stores, older RedisJobStore, any failure) the data is read through the scheduler.
     * Manual one-shot triggers (triggerJob) are included, so listing can show a pending manual run. exportJobs()
     * and getExistingJobs() skip those; they are not the job's configured schedule.
     */
    private array function getTriggerData() {
        try {
            var store=this.getJobStore();
            // only the Redis job store has the bulk read, other job stores (in-memory, JDBC) never try it
            if(!isNull(store) && findNoCase("RedisJobStore", store.getClass().getName())) {
                // an older RedisJobStore without the method: the call fails and we fall back
                var list=store.getAllTriggerDetails();
                var result=[];
                loop from=0 to=list.size()-1 index="local.i" {
                    var detail=list.get(i);
                    var jobDetail=detail.getJobDetail();
                    if(isNull(jobDetail)) continue; // trigger without a job
                    arrayAppend(result, {"trigger":detail.getTrigger(), "job":jobDetail, "state":detail.getState()});
                }
                return result;
            }
        }
        catch(any e) {
            log log=variables.logName type="debug" text="Quartz Scheduler: bulk read of triggers not available, reading through the scheduler: #e.message#";
        }

        var jobs=structNew("casesensitive");
        loop array=this.getJobs() item="local.job" {
            jobs[job.getKey().getName()]=job;
        }
        var data=[];
        loop array=this.getTriggers() item="local.trigger" {
            arrayAppend(data, {
                "trigger":trigger,
                "job":jobs[trigger.getJobKey().getName()],
                "state":this.getScheduler().getTriggerState(trigger.getKey())
            });
        }
        return data;
    }

    public function getTriggersAsQuery( boolean extended=false) {
        var triggerData=getTriggerData();

        var names=["jobLabel","jobName","jobGroup","schedule","scheduleType","scheduleTranslated","slug","endpoint","state","mayFireAgain","startTime","endTime","previousFireTime","nextFireTime","finalFireTime"];
        if(extended){
            arrayAppend(names, "key");
            arrayAppend(names, "jobDataMap");
            arrayAppend(names, "jobKey");
            arrayAppend(names, "jobDetail");
        }

        var qry=queryNew(names);
        loop array=triggerData item="local.entry" {
            var row=queryAddRow(qry);
            var trigger=entry.trigger;
            var job=entry.job;
            var dataMap=job.getJobDataMap();
            var state=entry.state;
            querySetCell(qry, "jobLabel", dataMap["label"]?:"",row);
            querySetCell(qry, "jobName", job.getName(),row);
            querySetCell(qry, "jobGroup", job.getGroup(),row);
            if(structKeyExists(dataMap, "slug")) querySetCell(qry, "slug", dataMap["slug"],row);
            if(structKeyExists(dataMap, "url")) querySetCell(qry, "endpoint", dataMap["url"],row);
            else if(structKeyExists(dataMap, "component")) querySetCell(qry, "endpoint", dataMap["component"],row);
            querySetCell(qry, "state", state.name(),row);
            querySetCell(qry, "mayFireAgain", trigger.mayFireAgain(),row);
            querySetCell(qry, "startTime", trigger.getStartTime(),row);
            querySetCell(qry, "endTime", trigger.getEndTime(),row);
            querySetCell(qry, "previousFireTime", trigger.getPreviousFireTime(),row);
            querySetCell(qry, "nextFireTime", trigger.getNextFireTime(),row);
            querySetCell(qry, "finalFireTime", trigger.getFinalFireTime(),row);
            // trigger type, not the job data map: a manual run shares the job's schedule=cron string
            var schedule=QuartzUtil::describeSchedule(trigger, dataMap);
            querySetCell(qry, "schedule", schedule.schedule,row);
            querySetCell(qry, "scheduleType", schedule.scheduleType,row);
            querySetCell(qry, "scheduleTranslated", schedule.scheduleTranslated,row);
            if(extended){
                querySetCell(qry, "key", trigger.getKey(),row);
                querySetCell(qry, "jobDataMap", job.getJobDataMap(),row);
                querySetCell(qry, "jobKey", job.getKey(),row);
                querySetCell(qry, "jobDetail", job,row);
            }
        }
        return qry;
    }

    public function exportJobs(boolean extended=false) {
        var triggers=getTriggers();
        var jobs=structNew("casesensitive"); // job names are case-sensitive (LDEV-7233)
        loop array=getJobs() item="local.job" {
            jobs[job.getKey().getName()]=job;
        }
        
        var arr=[];
        loop array=triggers item="local.trigger" {
            // triggerJob() leaves a one-shot beside the configured trigger; writing it would duplicate the job
            if(QuartzUtil::isManualTrigger(trigger)) continue;
            // a trigger without a JobDetail (orphan in the store) cannot be exported; skip it instead of failing the whole export (LDEV-6780)
            if(!structKeyExists(jobs, trigger.getJobKey().getName())) {
                log log=variables.logName type="warn" text="Quartz Scheduler: trigger [#trigger.getKey().toString()#] has no job [#trigger.getJobKey().toString()#], skipped in export";
                continue;
            }
            var sct=[:];
            arrayAppend(arr, sct);
            var job=jobs[trigger.getJobKey().getName()];
            var dataMap=job.getJobDataMap();
            var state=getScheduler().getTriggerState(trigger.getKey());
            if(extended) {
                sct["name"]=trigger.getJobKey().getName();
                sct["group"]=job.getGroup();
            }
            
            sct["label"]=dataMap["label"];
            if(structKeyExists(dataMap, "slug")) sct["slug"]=dataMap["slug"];
            if(structKeyExists(dataMap, "url")) sct["url"]=dataMap["url"];
            else if(structKeyExists(dataMap, "component")) sct["component"]=dataMap["component"];
            
            if(structKeyExists(dataMap, "cron")) sct["cron"]=dataMap["cron"];
            else if(structKeyExists(dataMap, "interval")) sct["interval"]=dataMap["interval"];

            var time=trigger.getStartTime();
            if(!isNull(time) && time>now()) sct["startAt"]= time;
            var time=trigger.getEndTime()
            if(!isNull(time) ) sct["endAt"]= time;
            
            sct["pause"]="PAUSED"==state.name();

            // set custom data
            loop collection=dataMap index="local.k" item="local.v" {
                if(!structKeyExists(sct,k) && k!="log")sct[k]=v;
            }
        }
        return arr;
    }

    public function exportJob( string name, string group) {
        loop array=exportJobs(true) item="local.data" {
            if(data.group==group && data.name==name) {
                structDelete(data, "name");
                structDelete(data, "group");
                return data;
            }
        }
    }

    public function getJobsAsQuery( boolean extended=false) {
        var jobs=getJobs();
        var names=["label","name","group","slug","url","component"];
        if(extended){
            arrayAppend(names, "dataMap");
            arrayAppend(names, "key");
            arrayAppend(names, "detail");
        }
            

        var qry=queryNew(names);
        loop array=jobs item="local.job" {
            var row=queryAddRow(qry);
            var dataMap=job.getJobDataMap();
            querySetCell(qry, "label", dataMap["label"]?:"",row);
            querySetCell(qry, "name", job.getName(),row);
            querySetCell(qry, "group", job.getGroup(),row);
            if(structKeyExists(dataMap, "slug")) querySetCell(qry, "slug", dataMap["slug"],row);
            if(structKeyExists(dataMap, "url")) querySetCell(qry, "url", dataMap["url"],row);
            else if(structKeyExists(dataMap, "component")) querySetCell(qry, "component", dataMap["component"],row);

            if(extended){
                querySetCell(qry, "dataMap", dataMap,row);
                querySetCell(qry, "key", job.getKey(),row);
                querySetCell(qry, "detail", job,row);
            }
        }
        return qry;
    }

    public function getJobsAsStruct() {
        var jobs=[:];
        loop array=getJobs() item="local.job" {
            jobs[job.getName()]=job;
        }
        return jobs;
    }

    public static function getTriggerForJob(string name, string group, boolean extended=false) {
        var triggers=getTriggersAsQuery(extended); 
        var jobs=getJobsAsQuery(extended);
        var data=[:];
        var manual=[:];
        loop query=triggers {
            if(name==triggers.jobName && group==triggers.jobGroup) {
                var row=[:];
                loop array=queryColumnArray(triggers) item="local.col" {
                    row[col]=triggers[col];
                }
                // a pending manual run shares the job; callers want the configured schedule
                if((triggers.scheduleType?:"")=="manual") {
                    if(!structCount(manual)) manual=row;
                    continue;
                }
                data=row;
                break;
            }
        }
        if(!structCount(data)) data=manual;
        loop query=jobs {
            if(name==jobs.name && group==jobs.group) {
                loop array=queryColumnArray(jobs) item="local.col" {
                    data[col]=jobs[col];
                }
                break;
            }
        }
        if(structCount(data)) return data;
        throw "no matching trigger found";
    }

    public static function resolveEnvVar(coll, doDuplicate=true) {
        var org=coll;
        if(doDuplicate) coll=duplicate(coll,true);
        loop collection=coll index="local.k" item="local.v" {
            if(!isSimpleValue(v)) {
                resolveEnvVar(v,false);
                continue;
            }
            v=trim(v);
            if(left(v,2)=='${' && right(v,1)=='}') {
                v = trim(mid(v,3,len(v)-3));
                coll[k]=server.system.environment[v];
            }
        }
        return coll;
    }

    public static function asString(obj) {
        return obj&"";
    }

    public function getMetadataAsStruct() {
        var meta=[:];
        var raw=this.getMetadata();
        if(!isNull(raw)) {
            // Get scheduler metadata
            //meta["raw"] = raw;
            meta["version"] = raw.getVersion();
            meta["summary"] = raw.getSummary();
            meta["runningSince"] = raw.getRunningSince();
            meta["schedulerName"] = raw.getSchedulerName();
            meta["schedulerInstanceId"] = raw.getSchedulerInstanceId();
            meta["numberOfJobsExecuted"] = raw.getNumberOfJobsExecuted();
            meta["threadPoolClass"] = raw.getThreadPoolClass().getName();
            meta["threadPoolSize"] = raw.getThreadPoolSize();
            if(!isNull(variables.batchTriggerAcquisitionMaxCount)) meta["batchTriggerAcquisitionMaxCount"] = variables.batchTriggerAcquisitionMaxCount;
            meta["inStandbyMode"] = raw.isInStandbyMode();
            meta["schedulerRemote"] = raw.isSchedulerRemote();
            meta["shutdown"] = raw.isShutdown();
            meta["started"] = raw.isStarted();
            
            // Job store
            meta["jobStoreClass"] = raw.getJobStoreClass().getName();
            meta["jobStoreSupportsPersistence"] = raw.isJobStoreSupportsPersistence();
            meta["jobStoreClustered"] = raw.isJobStoreClustered();
            var js=this.getJobStore();
            if(!isNull(js)) {
                
                meta["jobStore"] = {
                    //"clusterCheckinInterval":js.getClusterCheckinInterval()
                    //,"raw":js
                };
                meta["started"] = raw.isStarted();
            }
            

            
            // type
            if(find("jdbcjobstore", meta["jobStoreClass"])) meta["jobStoreType"]="JDBC";
            else if(find("RedisJobStore", meta["jobStoreClass"])) meta["jobStoreType"]="Redis";
            else if(find("RAMJobStore", meta["jobStoreClass"])) meta["jobStoreType"]="Memory";
            else  meta["jobStoreType"]=listLast(meta["jobStoreClass"],".");
        }
        return meta;
	}

    /**
     * true when both job data maps have the same keys and values; the keys in the list "ignore" are not compared
     */
    public static function isJobDataMapEqual(left, right, string ignore="") {
        loop collection=left index="local.k" item="local.v" {
            if(listFindNoCase(arguments.ignore, k)) continue;
            if(!structKeyExists(right, k)) return false;
            if(v!=right[k]) return false;
        }
        loop collection=right index="local.k" item="local.v" {
            if(listFindNoCase(arguments.ignore, k)) continue;
            if(!structKeyExists(left, k)) return false;
        }
        return true;
    }

    public function getListenersAsArray(boolean extended=false) {
        var raw=getListeners();
        var config=getConfig();
       
        var confListeners={};
        if(structKeyExists(config, "listeners")) {
            loop array=config.listeners item="local.l" {
                var tmp=duplicate(l);
                structDelete(tmp, "component",false);
                confListeners[l.component?:""]=tmp;
            }
        }
        var listeners=[];
        if(!isNull(raw)) {
            loop array=raw item="local.record" {
                var cfc=record.cfc?:record._toComponent(); // newver version of Lucee provide the field "cfc", older have the method _toComponent
                var path=getMetaData(cfc).fullname;
                var conf=confListeners[path]?:"";
                
                var desc="";
                try {
                    desc=cfc.getDescription();
                }
                catch(e) {}
                if(extended) {
                    arrayAppend(listeners, [
                        "name":record.getName()
                        ,"component":path
                        ,"description":desc
                        ,"config":conf
                    ]);
                }
                else {
                    var data=[:];
                    data["component"]=path;
                    loop struct=conf?:{} index="local.k" item="local.v" {
                        data[k]=v;
                    }
                    arrayAppend(listeners, data);
                }
            }
        }
        return listeners;
    }
}