target triple = "rd32i"

declare i32 @rd32i_add(i32, i32)
declare void @rd32i_check_stack()

define i32 @add_twice(i32 %a, i32 %b) {
  %partial = notail call i32 @rd32i_add(i32 %a, i32 %b)
  call void @rd32i_check_stack()
  %result = notail call i32 @rd32i_add(i32 %partial, i32 %b)
  ret i32 %result
}
