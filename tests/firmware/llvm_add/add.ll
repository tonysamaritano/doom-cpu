target triple = "rd32i"

define i32 @rd32i_add(i32 %lhs, i32 %rhs) {
  %sum = add i32 %lhs, %rhs
  ret i32 %sum
}
