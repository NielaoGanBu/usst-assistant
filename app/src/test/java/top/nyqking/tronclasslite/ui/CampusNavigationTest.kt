package top.nyqking.tronclasslite.ui

import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import top.nyqking.kb.ScheduleNavigation
import top.nyqking.tronclasslite.MainActivity
import top.nyqking.tronclasslite.campusAction
import top.nyqking.tronclasslite.data.Course
import top.nyqking.tronclasslite.data.TodoItem

class CampusNavigationTest {
    @Test fun threeSchoolPagesKeepDayWeekAndStudyDestinationsWithoutCameraOrRollcall() {
        val pages = DockPage.pages(usst = true)
        assertEquals(listOf("今天", "学习", "校园"), pages.map { it.label })
        assertEquals(DockPage.Today, pages.single { LiteTab.Schedule in it })
        assertEquals(LiteTab.Today, DockPage.Today.target(LiteTab.Tools))
        assertEquals(DockPage.Study, pages.single { LiteTab.Tasks in it })
        assertEquals(DockPage.Study, pages.single { LiteTab.Courses in it })
        assertTrue(pages.none { LiteTab.Rollcall in it })
        for (tab in LiteTab.entries - LiteTab.Rollcall) {
            val page = pages.single { tab in it }
            assertEquals(tab, page.target(tab))
        }
        assertEquals(LiteTab.Tasks, DockPage.Study.target(LiteTab.Today))
        assertEquals(LiteTab.Courses, DockPage.Study.target(LiteTab.Courses))
    }

    @Test fun customSiteOnlyGetsTheOriginalClassroomPages() {
        val other = DockPage.pages(usst = false)
        assertEquals(listOf(LiteTab.Rollcall, LiteTab.Tasks, LiteTab.Courses), other.map { it.section })
        assertFalse(other.any { it.section.academic })
        assertEquals(LiteTab.Tasks, DockPage.Tasks.target(LiteTab.Courses))
        assertEquals(LiteTab.Courses, DockPage.Courses.target(LiteTab.Tasks))
    }

    @Test fun notificationWidgetsAndTileDoNotDependOnOrdinalOrAcceptArbitraryTargets() {
        assertEquals(LiteTab.Rollcall, campusAction(MainActivity.OPEN_ROLLCALL))
        assertEquals(LiteTab.Today, campusAction(ScheduleNavigation.TODAY))
        assertEquals(LiteTab.Schedule, campusAction(ScheduleNavigation.WEEK))
        assertEquals(LiteTab.Tools, campusAction(ScheduleNavigation.SELECTION))
        for (other in listOf(null, "0", "3", "android.intent.action.VIEW", "ssgl.usst.edu.cn", "SHOW_WEEK")) {
            assertNull(campusAction(other))
        }
    }

    @Test fun aPastOrUnknownDeadlineCannotBuryTheNextSubmission() {
        val at = Instant.parse("2026-12-19T14:00:00Z")
        fun todo(delta: Long) = TodoItem(delta, endTime = at.plusSeconds(delta).toString())
        val invalid = TodoItem(1234, endTime = "invalid")
        val now = at.toEpochMilli()
        val list = listOf(invalid, TodoItem(123), todo(-60), todo(-1))
        assertEquals(todo(-1), nextDeadline(list, now))
        assertEquals(todo(30), nextDeadline(list + todo(120) + todo(30), now))
        assertEquals(todo(0), nextDeadline(list + todo(0), now))
        assertNull(nextDeadline(listOf(invalid, TodoItem(0)), now))
    }

    @Test fun studySearchIncludesTeacherAndCodeAndSortsDeadlinesBeforeUndatedWork() {
        val courses = listOf(Course(7, "大学物理", code = "PHY-101", instructors = listOf("张老师")))
        val todos = listOf(TodoItem(1, "无截止", courseId = 7),
            TodoItem(2, "第二份报告", courseId = 7, endTime = "2026-12-30T18:00:00Z"),
            TodoItem(3, "第一份报告", courseId = 7, endTime = "2026-12-30T16:00:00Z"),
            TodoItem(4, "实验记录", courseId = 8, courseName = "工程光学"))
        for (query in listOf(" 张老师 ", "phy-10", "大学物理")) {
            assertEquals(listOf(3L, 2L, 1L), studyTasks(todos, courses, query).map { it.id })
        }
        assertEquals(listOf(4L), studyTasks(todos, courses, "工程光学").map { it.id })
        assertEquals(listOf(3L, 2L), studyTasks(todos, courses, "报告").map { it.id })
        assertTrue(studyTasks(todos, courses, "不存在").isEmpty())
    }

    @Test fun expandingOnlyHidesWorkBeyondTheNextTwentyFourHours() {
        val now = Instant.parse("2026-12-25T14:00:00Z")
        fun item(hours: Long) = TodoItem(hours, endTime = now.plusSeconds(hours * 3600).toString())
        for (count in listOf(0, 1, 5, 12)) {
            assertEquals(count.coerceAtMost(5), studyLimit(List(count) { item(25L + it) }, now.toEpochMilli()))
        }
        val tasks = listOf(-72L, -1L, 0L, 1L, 2L, 3L, 24L, 25L).map(::item) + TodoItem(88)
        assertEquals(7, studyLimit(tasks, now.toEpochMilli()))
    }
}
