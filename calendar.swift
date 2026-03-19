import EventKit
import Foundation

let store = EKEventStore()

func requestAccess() -> Bool {
    let semaphore = DispatchSemaphore(value: 0)
    var granted = false
    if #available(macOS 14.0, *) {
        store.requestFullAccessToEvents { g, _ in
            granted = g
            semaphore.signal()
        }
    } else {
        store.requestAccess(to: .event) { g, _ in
            granted = g
            semaphore.signal()
        }
    }
    semaphore.wait()
    return granted
}

func listCalendars() {
    let calendars = store.calendars(for: .event)
    for cal in calendars.sorted(by: { $0.title < $1.title }) {
        print("\(cal.title)")
    }
}

func listEvents(calendarName: String?, daysAhead: Int = 7, daysBefore: Int = 0) {
    let calendars: [EKCalendar]
    if let name = calendarName {
        calendars = store.calendars(for: .event).filter { $0.title == name }
        if calendars.isEmpty {
            print("错误：找不到日历「\(name)」")
            return
        }
    } else {
        calendars = store.calendars(for: .event)
    }

    let now = Date()
    let start = Calendar.current.date(byAdding: .day, value: -daysBefore, to: Calendar.current.startOfDay(for: now))!
    let end = Calendar.current.date(byAdding: .day, value: daysAhead, to: Calendar.current.startOfDay(for: now))!
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
    let events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }

    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm"
    let dayF = DateFormatter()
    dayF.dateFormat = "yyyy-MM-dd"

    var currentDay = ""
    for event in events {
        let day = dayF.string(from: event.startDate)
        if day != currentDay {
            if !currentDay.isEmpty { print("") }
            print("── \(day) ──")
            currentDay = day
        }
        let startStr = df.string(from: event.startDate)
        let endStr = df.string(from: event.endDate)
        let calName = event.calendar.title
        if event.isAllDay {
            print("  [全天] \(event.title ?? "") (\(calName))")
        } else {
            print("  \(startStr) ~ \(endStr) \(event.title ?? "") (\(calName))")
        }
    }
    if events.isEmpty {
        print("无日程")
    }
}

func addEvent(calendarName: String, title: String, startDateStr: String, endDateStr: String?, allDay: Bool) {
    let calendars = store.calendars(for: .event)
    guard let cal = calendars.first(where: { $0.title == calendarName }) else {
        print("错误：找不到日历「\(calendarName)」")
        return
    }

    let event = EKEvent(eventStore: store)
    event.title = title
    event.calendar = cal

    let df = DateFormatter()
    df.locale = Locale(identifier: "zh_CN")

    if allDay {
        df.dateFormat = "yyyy-MM-dd"
        guard let start = df.date(from: startDateStr) else {
            print("错误：日期格式不正确，应为 yyyy-MM-dd")
            return
        }
        event.startDate = start
        event.endDate = endDateStr.flatMap { df.date(from: $0) } ?? start
        event.isAllDay = true
    } else {
        df.dateFormat = "yyyy-MM-dd HH:mm"
        guard let start = df.date(from: startDateStr) else {
            print("错误：日期格式不正确，应为 yyyy-MM-dd HH:mm")
            return
        }
        event.startDate = start
        if let endStr = endDateStr, let end = df.date(from: endStr) {
            event.endDate = end
        } else {
            event.endDate = Calendar.current.date(byAdding: .hour, value: 1, to: start)!
        }
    }

    // 提前15分钟提醒
    event.addAlarm(EKAlarm(relativeOffset: -15 * 60))

    do {
        try store.save(event, span: .thisEvent)
        print("已创建：\(title)")
    } catch {
        print("错误：\(error.localizedDescription)")
    }
}

func searchEvents(keyword: String, daysRange: Int = 90) {
    let calendars = store.calendars(for: .event)
    let now = Date()
    let start = Calendar.current.date(byAdding: .day, value: -daysRange, to: now)!
    let end = Calendar.current.date(byAdding: .day, value: daysRange, to: now)!
    let predicate = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
    let events = store.events(matching: predicate).filter { ($0.title ?? "").contains(keyword) }

    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH:mm"

    for event in events.sorted(by: { $0.startDate < $1.startDate }) {
        let calName = event.calendar.title
        if event.isAllDay {
            let dayF = DateFormatter()
            dayF.dateFormat = "yyyy-MM-dd"
            print("[\(calName)] \(dayF.string(from: event.startDate)) [全天] \(event.title ?? "")")
        } else {
            print("[\(calName)] \(df.string(from: event.startDate)) \(event.title ?? "")")
        }
    }
    if events.isEmpty {
        print("未找到包含「\(keyword)」的日程")
    }
}

func todayEvents() {
    listEvents(calendarName: nil, daysAhead: 1, daysBefore: 0)
}

func printUsage() {
    print("""
    calendar - 日历管理工具

    用法:
      calendar calendars                                     列出所有日历
      calendar today                                         今天的日程
      calendar list [日历名] [--days N] [--before N]           列出日程（默认未来7天）
      calendar add <日历名> <标题> <开始时间> [结束时间]         创建日程（时间格式: 2026-03-20 14:00）
      calendar add <日历名> <标题> <日期> --allday             创建全天日程（日期格式: 2026-03-20）
      calendar search <关键词> [--days N]                     搜索日程（默认前后90天）
    """)
}

// Main
guard requestAccess() else {
    print("错误：无法访问日历，请在系统设置中授权")
    exit(1)
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    printUsage()
    exit(0)
}

switch args[1] {
case "calendars":
    listCalendars()
case "today":
    todayEvents()
case "list":
    let calName = args.count >= 3 && !args[2].hasPrefix("--") ? args[2] : nil
    var days = 7
    var before = 0
    for i in 0..<args.count {
        if args[i] == "--days" && i + 1 < args.count { days = Int(args[i + 1]) ?? 7 }
        if args[i] == "--before" && i + 1 < args.count { before = Int(args[i + 1]) ?? 0 }
    }
    listEvents(calendarName: calName, daysAhead: days, daysBefore: before)
case "add":
    guard args.count >= 5 else { print("用法: calendar add <日历名> <标题> <开始时间> [结束时间]"); exit(1) }
    let calName = args[2]
    let title = args[3]
    let allDay = args.contains("--allday")
    if allDay {
        addEvent(calendarName: calName, title: title, startDateStr: args[4], endDateStr: args.count >= 6 && !args[5].hasPrefix("--") ? args[5] : nil, allDay: true)
    } else {
        // 时间格式: yyyy-MM-dd HH:mm
        let startStr = args.count >= 6 ? "\(args[4]) \(args[5])" : args[4]
        var endStr: String? = nil
        if args.count >= 8 && !args[6].hasPrefix("--") {
            endStr = "\(args[6]) \(args[7])"
        }
        addEvent(calendarName: calName, title: title, startDateStr: startStr, endDateStr: endStr, allDay: false)
    }
case "search":
    guard args.count >= 3 else { print("用法: calendar search <关键词>"); exit(1) }
    var days = 90
    for i in 0..<args.count {
        if args[i] == "--days" && i + 1 < args.count { days = Int(args[i + 1]) ?? 90 }
    }
    searchEvents(keyword: args[2], daysRange: days)
default:
    printUsage()
}
