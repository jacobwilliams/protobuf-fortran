!> Build a message, write it to a file, read it back.
!>
!> Run with `fpm run --example station_file`. It writes `station.bin`, which
!> protoc can decode:
!>
!>     protoc --decode=weather.Station -I example/protos weather.proto < station.bin
program station_file
    use pb_runtime, only: int8, int64, real64, PB_OK
    use weather_weather_pb, only: station, station_location, station_tags_entry, reading, &
        CLEAR, RAIN, STATION_POWER_NOT_SET, STATION_POWER_MAINS, STATION_POWER_BATTERY_VOLTS
    implicit none

    character(len=*), parameter :: path = 'station.bin'
    type(station) :: s, back
    integer(int8), allocatable :: bytes(:)
    character(len=:), allocatable :: errmsg
    integer :: stat, i

    ! ---- build ---------------------------------------------------------------
    s%id = 'KBOS'
    s%name = 'Boston Logan'
    allocate(s%location)                  ! a message field is present when allocated
    s%location%lat = 42.3656_real64
    s%location%lon = -71.0096_real64

    allocate(s%readings(2))
    s%readings(1)%time = 1767225600_int64
    s%readings(1)%temperature = -3.5_real64
    s%readings(1)%sky = CLEAR
    s%readings(1)%wind = 4.1_real64
    s%readings(1)%has_wind = .true.       ! proto3 `optional`: set has_ yourself
    s%readings(2)%time = 1767229200_int64
    s%readings(2)%temperature = -2.0_real64
    s%readings(2)%sky = RAIN
    s%readings(2)%rain_mm = [0.2, 0.0, 0.6]   ! wind not set: anemometer failed

    s%tags = [station_tags_entry(key='network', value='ASOS'), &
              station_tags_entry(key='icao', value='KBOS')]

    s%power_case = STATION_POWER_BATTERY_VOLTS   ! oneof: set the case and the member
    s%battery_volts = 12.6_real64

    ! ---- write ---------------------------------------------------------------
    bytes = s%serialize()
    call write_file(path, bytes)
    print '(a,i0,a)', 'wrote ', size(bytes), ' bytes to ' // path

    ! ---- read ----------------------------------------------------------------
    call read_file(path, bytes)
    call back%parse(bytes, stat, errmsg)
    if (stat /= PB_OK) error stop 'parse failed: ' // errmsg

    print '(a)', back%id // ' (' // back%name // ')'
    if (allocated(back%location)) print '(a,f0.4,a,f0.4)', '  at ', back%location%lat, ', ', back%location%lon
    do i = 1, size(back%readings)
        associate (r => back%readings(i))
            print '(a,i0,a,f0.1,a)', '  t=', r%time, '  ', r%temperature, ' C'
            if (r%has_wind) then
                print '(a,f0.1,a)', '    wind ', r%wind, ' m/s'
            else
                print '(a)', '    wind missing'
            end if
            if (size(r%rain_mm) > 0) print '(a,f3.1,a)', '    rain ', sum(r%rain_mm), ' mm'
        end associate
    end do
    do i = 1, size(back%tags)
        print '(a)', '  ' // back%tags(i)%key // ' = ' // back%tags(i)%value
    end do
    select case (back%power_case)
    case (STATION_POWER_MAINS);         print '(a)', '  mains power'
    case (STATION_POWER_BATTERY_VOLTS); print '(a,f0.1,a)', '  battery ', back%battery_volts, ' V'
    case (STATION_POWER_NOT_SET);       print '(a)', '  power unknown'
    end select

contains

    !> Write bytes to a file, replacing it.
    subroutine write_file(name, b)
        character(len=*), intent(in) :: name
        integer(int8), intent(in) :: b(:)
        integer :: u
        open(newunit=u, file=name, access='stream', form='unformatted', status='replace', action='write')
        write(u) b
        close(u)
    end subroutine write_file

    !> Read a whole file.
    subroutine read_file(name, b)
        character(len=*), intent(in) :: name
        integer(int8), allocatable, intent(out) :: b(:)
        integer :: u, n
        open(newunit=u, file=name, access='stream', form='unformatted', status='old', action='read')
        inquire(unit=u, size=n)
        allocate(b(n))
        if (n > 0) read(u) b
        close(u)
    end subroutine read_file

end program station_file
