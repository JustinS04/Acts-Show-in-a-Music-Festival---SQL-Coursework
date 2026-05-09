<!-- This is a template for the README.md that you should submit. For instructions on how to get started, see INSTRUCTIONS.md -->
# Design Choices

<!-- 

I believe there could be 3 improvements I can make for the database, first is to avoid data redundancy in the ticket table, second is setting the ticket status if gigs are cancelled, and lastly creating a mutually exclusive act gig table details.

For the first improvement, I can see that the current ticket table creates data redundancy and hard to make updates if customer details are changed. For instance, the ticket table stores customername and customeremail repeatedly for every single ticket, which requires a huge memory to have different rows for the same customer for multiple acts (regulars), and difficulty in changing customer email if they updated it. Hence, I would propose creating a separate customer table containing customer_id as the primary key, email, name, and some other details in the future. The ticket table would then simply reference customer_id via a foreign key. Therefore, this ensures customer data is stored in just one place, enhancing the database to reduce storage space and eliminate the risk of conflicting customer details in multiple acts/gigs.

Morevoer, the second current issue I see refining is the modification of cost of sold tickets to 0 when a gig is cancelled. In a real world ticketing scenario (e.g. movie or concerts), this is dangerous because it permanently erases the history of the transaction. Just imagine a customer has already made a transaction, but because the gig was cancelled by the organiser, the sold ticket cost turn to 0, resulting in no records of every price/transaction made by the customers, especially when different customers may have paid different price (promo, deals, etc). Once the update runs, the system loses all record of the ticket price, making it impossible to calculate potential lost revenue or audit historical sales accurately. Thus, I would add a status column to the ticket table like 'Active' and 'Refunded', instead of overwriting the cost. As a result, this approach can preserve the original financial data for historical reporting while still allowing the application to treat the ticket as invalid. 

Finally, another potential improvement is to define the act_gig table mutually exclusively. When defining table definition or any structure, I have to be mutually exclusive, setting key differences within and between tables. Now, act_gig has both the financials (fee) and the schedule(time), which is fairly mixed up. Currently, if an act performs two times, I must duplicate the row in act_gig. This duplication forces the storage of the fee redundantly, just because rule 3 mentions that an act receives only once fee per gig regardless of number of acts performed. Therefore, I would divide act_gig into two tables.
    1. gig_booking, where it stores the act contract details like gigID, actID, agreed_fee (previously actgigfee).
    2. gig_performance, where it stores the schedules of the acts like gigID, actID, ontime, duration. This will help us to avoid duplicating the financial data while linking time slots to act booking.
-->

# Task Implementations

<!-- For each of the tasks below, please write around 100-200 words explaining how your solution works (describing the behaviour of your SQL statements/queries) -->

## Task 1
<!-- Task 1 aims to retrieve the complete line-up for a given gig. For each gigID prompted, the goal is to display every act performing in that gig together with their start time (On Time) and ending time (Off Time). The output will list acts in chronological order and present time using a 24-hour clock without seconds.

To achieve this, I use a single SQL query on the act_gig table by joining it with the act table to get the act names. Then, rather than using the raw timestamps, the start and end times are formatted into hours and minutes which converts the timestamp into a clean 24-hour time string with the TO_CHAR function. The finishing time is then calculated by adding the act's duration to the start time (ag.ontime + (ag.duration * INTERVAL '1 minute')), then format it similarly. 

Finally, the results are ordered by ontime ascendingly so that the output reflects the actual chronological order of the gig. -->

## Task 2
<!-- Task 2 focuses on creating a complete new gig in the system, and essentially to follow all business rules. The task2 method receives multiple required parameters to insert data into a new gig, each respectively involve data in different tables like gig, gig_ticket, and act_gig. To implement this, I use a transaction at the start and end (auto commit false/true) so that either the entire gig is created successfully or none of the insertion statements is executed. This prevents certain data being left behind if any part of the gig violates a business rule and prevents ghost data.

The process works in four key steps:
    1. Retrieve the venueID based on the venue name. If there's no such venue, it will rollback.
    2. Insert the new gig into the gig table and fetch its generated gigID with RETURN_GENERATED_KEYS from preparedstatement
    3. With the gigID, I insert the adult ticket type into gig_ticket and iterate through the ActPerformanceDetails to insert all acts into act_gig
    4. Call the check_gig_rules_logic in schema to validate all the formats. This will ensure that all rules are met, and validates the constraints like ensuring 10-30 mins interval.

At this point after the insertions and validation, if any rule is broken, the entire transaction rolls back and restores the database to the exact state before the method was called. --> 

## Task 3
<!-- Task 3 handles the transaction of a customer booking a ticket. This task3 method accepts ticket details such as gigID, customer details, and ticket type for validation to book a ticket. I need to ensure that all bookings are only processed for active gigs ('G') and valid ticket types and ensure its within the venue capacity. This task is also wrapped around the transaction to ensure that if any rules fail, no data will be added.

Firstly, I execute a SELECT query to join gig_ticket and gig to retrieve the specific price for the requested ticket type, and essentially all gigs must be with 'G' status so I know its happening. This ensures the system never attempts to sell tickets for cancelled gigs or wrong ticket types.

The logic is that, if a valid price is returned, I proceed to insert the booking into the ticket table. Essentially, I'm not using a SELECT COUNT(*) method to check if the venue is full. Instead, I rely on the trigger_check_capacity in schema.sql to raise exception when venue capacity is reached, right before the insertion so that I know there's space to insert a new ticket/customer. If exception are raised (like venue full), it will rollback.  -->

## Task 4
<!-- 
Task 4 will focus on the cancellation of an act or the entire gig. There's two things to take note, first is removing an act requires shifting all subsequent acts backward to close the time gap, and second is to ensure no business rules are violated while shifting. 

Before I execute any queries and stuff, I first check if the gig is already cancelled with the given gigID. If yes, it will exit without making changes.After this, I will move into the key operations. First, I begin by selecting the view_act_schedule to determine if the target act is a headline act (0 subsequent acts). 

    1. If it is a headline act, I immediately rollback and call my helper method cancelGig to cancel the gig entirely. 

    2. If it is not a headline act, I will DELETE the act and perform an UPDATE on act_gig to subtract the cancelled act's duration from the ontime of all subsequent acts. However, since an act may perform multiple times like twice, I use an ArrayList method to iterate through every performance and shift all acts backward by the deleted act's duration. Essentially, I perform these time shifts after deleting the act.

    3. The check_act_rules from schema triggers use TG_OP to identify UPDATE operation to ignore the row's original timing (OLD.ontime), and also avoid overlap which can ensure the logic compares the new time agaisnt other acts. For instance, I want to shift an act from 8:30 to 8:00. If I don't ignore the act at 8:30, the database treat it as existed. Hence, I must ignore the 8:30 act to prove the slot is actually free for me to move into. 

    4. After deleting and shifting the act, I execute the check_gig_rules_logic function (similar to task 2) to capture any potential errors. 

All these operations are also done in a transaction (true/false commit). If any of these implementations causes a violation of any business rules, the triggers in schema.sql will raise an exception (resulting in a SQLException), rolls back the act cancellation, and potentially cancelling the whole gig. 
 -->

## Task 5
<!-- Task 5 aims to calculate the number of additional tickets needed to cover the costs of each gig. It involves the venue hire cost and act fees against the current revenue from ticket sales.

Firstly, I implemented this entirely using a SQL View method, view_tickets_needed, so that I could simply query this view without stackup codes in GigSystem. This view itself consist of multiple important columns: total act fees in a gig, total ticket sales revenue, and the remaining cheapest ticket prices. Altogether forming a joined table, and with the calculation logic of (Total cost - current revenue) /Cheapest ticket price to obtain the tickets needed.

The most complex part of this task is to enforce Rule 3 where acts only receive one fee per gig. Initially I tried using a simple sum of the act_gig table and it was incorrect if an act performs multiple rounds. To resolve this, I used a subquery that groups by gigID and actID first, taking the MAX(actgigfee) to ensure each act's fee is counted exactly once per gig.

Finally, I then calculate the remaining balance required, divide it by the minimum ticket price, and use CEIL to round up to the nearest whole ticket. The GREATEST(0,..) function ensures that gigs that sold enough tickets never return a negative number under "ticket_needed" column. -->

## Task 6
<!-- Task 6 aims to display the total number of tickets that each "headline" act has sold in each year, and also ensuring the gigs are in 'G' status (not cancelled). This task6 method requires two complicated different order: acts with the lower total sales must appear first, which means if an act has the lowest total sales it will appear at the first few columns. And within each act, the years must be chronological with the 'Total' row last of the act categories..

So essentially, I solved this by creating a chain of 3 SQL Views. First, headline_gigs identifies the headline act for every valid gig by finding the act with the latest ontime or if it is the only act. Then, headline_ticket_sales_yearly and headline_ticket_sales_total both presents similar objective, which is ticket sales/performance, just differ by year and total. 

Then after creating these views, in Java, I use UNION ALL to combine these tables. To satisfy the sorting criteria, I expanded the yearly ticket sales rows by joining them with the headline_ticket_sales_total view. Also, to ensure acts are ordered by their 'Total' figure, I included the act's grand total on every single row. This allows me to sort the acts by their total ticket sales, rather than just their yearly sales, and I got to keep the groups correctly ordered. This ensures acts are grouped and ordered by their overall ticket sales success performance. Finally, within each group, I use a helper column (ord) to force the 'Total' summary row to strictly appear at the bottom after the chronological years. -->

## Task 7
<!-- This task aims to find the regular customers for each act that has performed as a headline performance. I need to identify which customers consitently turn up to headline performances, but the definition of regular is very specific, which is the customer needs to attend at least one headline gig for that act in every calendar year in which the act headlined a gig. So, to support this, I have two helper views: 

    1. headline_gigs - this view lists all gigs where an act was the headline act and the gig dates. It isolates only the headline (final or only) performances and ignores cancelled gigs. This helps to determine which acts have headlined and in which years they did so. 

    2. headline_regulars - this view lists the number of years each act has headlined and compares it with the number of years each customer attended the gig for that headline act. If the counts match, the customer is a regular. 

Essentially, task 7 output combines the list of regular customers with acts that have no regulars. I first identify different act names from the headline_gigs table and left join it with the headline_regulars. Now with this, I not only can see the acts that has regulars, I can see acts which have no regulars representing as None. Then, the results are then ordered alphabetically by act name, and regular customers are further ordered by the total number of headline gig tickets. -->

## Task 8
<!-- Task 8 is mainly finding economically feasible venue and act combinations for potential future gigs. The goal is to identify pairs where the organisers can break even with the potential revenue covering all the costs (selling out the venue at the average ticket price with venue hire cost and act standard fee).

The most essential logic of this task is the view table, venue_act_feasible, in schema.sql. To estimate the potential revenue, I need to know the average ticket price. I first calculate the average ticket price using a view avg_ticket_price, finding the average of all the ticket price among all the uncancelled gigs. Also, a very important factor when finding which venue may have which act as the feasible combination, its like performing a mathematical multiply function, hence I used a CROSS JOIN between the venue and act tables to generate every possible combination. For each combination, I calculated the break even point using the formula "CEIL((Venue Hire Cost + Act Standard Fee) / Average Ticket Price)".

With these combinations, the view filters these results using WHERE tickets_required <= venue.capacity which can ensure I only output valid options where the venue is large enough to hold the required audience. After defining the view table definition, I simply select from this view and apply the ordering by firstly the venue name (alphabetical), then by tickets required (highest first), and finally by act name. -->
