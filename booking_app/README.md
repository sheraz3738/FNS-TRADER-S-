# FNS TRADER'S Booking & Sales Application

A separate Flutter application project for **BA BA FALAK NAZ & SON'S TRADER'S (FNS TRADER'S)**.

## Target platforms
- Android
- iOS
- Web (responsive, Chrome-compatible)

## User roles
- Admin
- Sales staff
- Customer

## Main modules

### Sales staff
- Time Card: clock in/out and working-time record
- Start Route: route start/end and location tracking (permission-based)
- Shop Visit: shop check-in/check-out and visit history
- Booking: create customer/shop orders
- Promotions: view active offers and discounts
- Product Info: browse products, prices and availability
- Report: daily booking and sales reports
- Dashboard: personal performance summary
- Shop Census: register and maintain shop profiles
- Sync: synchronize data when connectivity returns
- Profile: staff details and settings

### Customer
- Registration and login
- Product catalogue and search
- Promotions and discounts
- Cart and order booking
- Order status and history
- Invoice / bill view
- Customer profile

### Admin
- Manage staff and customer accounts
- Manage products, prices, stock and promotions
- Review, confirm and cancel bookings
- View shop visits and route activity
- Sales, booking and staff reports
- Business dashboard

## Project safeguards
- This project is kept on the `booking-app` branch so the existing FNS TRADER'S application on `main` is not changed.
- Location tracking must be transparent and require device permission.
- Role-based access and secure backend rules are required before production use.
- iOS release requires Apple Developer signing; web and Android builds can be produced separately.
