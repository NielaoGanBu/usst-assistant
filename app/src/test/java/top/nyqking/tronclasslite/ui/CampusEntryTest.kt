package top.nyqking.tronclasslite.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import top.nyqking.kb.Schedule
import top.nyqking.tronclasslite.data.Course
import top.nyqking.tronclasslite.data.Fmt
import java.time.Instant

class CampusEntryTest {
    private val slot = Schedule.Course("物理", "一教 302", "王老师、陈老师", 1, 1, 2, setOf(1, 2))
    private val course = Course(1, "物理", "物理（双语）", "PHY-201", instructors = listOf("王老师"))

    @Test fun compactDeadlineTextUsesTheSameClockAcrossMidnight() {
        val now = Instant.parse("2026-09-09T15:59:00Z")
        fun remaining(minutes: Long) = Fmt.remaining(now.plusSeconds(minutes * 60).toString(),
            now.toEpochMilli(), compact = true)?.text
        assertEquals("剩 1 分", remaining(1))
        assertEquals("剩 1 小时", remaining(60))
        assertEquals("剩 8 小时 24 分", remaining(504))
        assertEquals("剩 1 天", remaining(1440))
        assertEquals("剩 1 天 1 小时", remaining(1500))
        assertEquals("已逾期 12 分", remaining(-12))
        assertEquals("明天 00:00", Fmt.shortDateTime(now.plusSeconds(60).toString(), now.toEpochMilli()))
        assertNull(Fmt.remaining(null, now.toEpochMilli(), compact = true))
    }

    @Test fun uniqueNameAndCompatibleTeacherOrCodeLinkToTheClassroom() {
        assertEquals(course, findClassroomCourse(slot, listOf(course)))
        assertEquals(course, findClassroomCourse(slot.copy(code = "PHY-201"), listOf(course)))
    }

    @Test fun mismatchedTeacherCodeDuplicateSectionAndCustomClassesStayLocal() {
        assertNull(findClassroomCourse(slot, listOf(course, course.copy(id = 2))))
        assertNull(findClassroomCourse(slot.copy(teacher = "林老师"), listOf(course)))
        assertNull(findClassroomCourse(slot.copy(code = "PHY-102"), listOf(course)))
        assertNull(findClassroomCourse(slot.copy(customId = "local"), listOf(course)))
        assertNull(findClassroomCourse(slot.copy(name = "物理学"), listOf(course)))
    }
}
