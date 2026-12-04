target triple = "rd32i"

define i32 @sum_until_zero(ptr %values) noinline {
entry:
  br label %loop

loop:
  %current = phi ptr [ %values, %entry ], [ %next, %body ]
  %sum = phi i32 [ 0, %entry ], [ %updated, %body ]
  %value = load i32, ptr %current, align 4
  %done = icmp eq i32 %value, 0
  br i1 %done, label %exit, label %body

body:
  %updated = add i32 %sum, %value
  %next = getelementptr inbounds i32, ptr %current, i32 1
  br label %loop

exit:
  ret i32 %sum
}

define void @sum_to_sram(ptr %values, ptr %result) {
  %sum = call i32 @sum_until_zero(ptr %values)
  store volatile i32 %sum, ptr %result, align 4
  ret void
}
