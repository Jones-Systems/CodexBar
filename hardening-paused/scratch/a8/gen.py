import re,sys
src=open(sys.argv[1]).read().split('\n')
def block(start_pat):
    i=next(k for k,l in enumerate(src) if start_pat in l)
    out=[];depth=0;started=False
    for l in src[i:]:
        out.append(l)
        depth+=l.count('{')-l.count('}')
        if '{' in l: started=True
        if started and depth==0: break
    return '\n'.join(out)
def arr(start_pat):
    i=next(k for k,l in enumerate(src) if start_pat in l)
    out=[]
    for l in src[i:]:
        out.append(l)
        if l.rstrip().endswith(']'): break
    return '\n'.join(out)
fns=[block('private static func parseResetDateWithMonth('),block('private static func explicitOccurrences('),
 block('private static func resolveOccurrence('),block('private static func yearlyOccurrences('),block('private static func dailyOccurrences('),
 block('private static func exactLocalOccurrences('),block('private static func hasASCIIDigit('),block('private static func hasMinuteSeparator('),
 block('private static func hasFourConsecutiveASCIIDigits('),block('private static func parseDate(')]
# resetDateFormatter has a closure ending with }() ; brace counting copes
fns.append(block('private static func resetDateFormatter('))
arrs=[arr('private static let '+n+' ') for n in ['resetTimeWithMinutes','resetTimeHourOnly','resetDateTimeWithExplicitYearWithMinutes','resetDateTimeWithExplicitYearHourOnly','resetDateTimeWithMinutes','resetDateTimeHourOnly']]
# main fn body from "let targetTimeZone" on
m=block('from text: String?,\n') if False else None
i=next(k for k,l in enumerate(src) if 'let targetTimeZone = timeZone ?? TimeZone.current' in l)
j=next(k for k in range(i,len(src)) if src[k]=='    }')
body='\n'.join(src[i:j])
main='''    static func parse(_ raw: String, timeZone: TimeZone?, now: Date, expectedWindow: TimeInterval?) -> Date? {
        guard let firstByte = raw.utf8.first else { return nil }
        let startsWithLetter = (0x41...0x5A).contains(firstByte) || (0x61...0x7A).contains(firstByte)
'''+body+'\n    }'
allc='\n\n'.join(arrs+[main]+fns)
old='import Foundation\n\nenum OldP {\n    private static let posixLocale = Locale(identifier: "en_US_POSIX")\n'+allc+'\n}\n'
new=allc
def sub(a,b,count=1):
    global new
    assert new.count(a)>=1,(a,new.count(a))
    new=new.replace(a,b) if count==0 else new.replace(a,b,count)
# the proposed fix: formatter and default date in GMT, fields read with a GMT calendar, occurrences with the target calendar
sub("let defaultDate = calendar.date(from: DateComponents(year: 2000, month: 1, day: 1))","let defaultDate = Self.wallClock.date(from: DateComponents(year: 2000, month: 1, day: 1))")
sub("timeZone: targetTimeZone, defaultDate","timeZone: Self.wallClock.timeZone, defaultDate")
sub("let comps = calendar.dateComponents(hasMinutes ? [.hour, .minute]","let comps = Self.wallClock.dateComponents(hasMinutes ? [.hour, .minute]")
sub("let tz = calendar.timeZone","let tz = Self.wallClock.timeZone")
sub("let comps = calendar.dateComponents(\n            hasMinutes ? [.month","let comps = Self.wallClock.dateComponents(\n            hasMinutes ? [.month")
sub("let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)","let components = Self.wallClock.dateComponents([.year, .month, .day, .hour, .minute], from: date)")
new='import Foundation\n\nenum NewP {\n    private static let posixLocale = Locale(identifier: "en_US_POSIX")\n    private static let wallClock: Calendar = {\n        var c = Calendar(identifier: .gregorian)\n        c.timeZone = TimeZone(secondsFromGMT: 0)!\n        return c\n    }()\n'+new.replace('ClaudeStatusProbe.resetDateFormatter','New.resetDateFormatter')+'\n}\n'
open(sys.argv[2]+'/Old.swift','w').write(old);open(sys.argv[2]+'/New.swift','w').write(new)
